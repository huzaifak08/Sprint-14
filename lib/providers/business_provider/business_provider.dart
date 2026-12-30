import 'dart:io';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:digital_munshi/cache/sync/cloud_loads.dart';
import 'package:digital_munshi/cache/init_cache.dart';
import 'package:digital_munshi/cache/sync/sync_merge.dart';
import 'package:digital_munshi/cache/sync/sync_utils.dart';
import 'package:digital_munshi/cache/tables/business_table.dart';
import 'package:digital_munshi/cache/tables/expense_table.dart';
import 'package:digital_munshi/cache/tables/participant_table.dart';
import 'package:digital_munshi/cache/tables/product_table.dart';
import 'package:digital_munshi/cache/tables/sale_table.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/models/business_model.dart';
import 'package:digital_munshi/permissions/permission.dart';
import 'package:digital_munshi/permissions/permission_denied.dart';
import 'package:digital_munshi/providers/business_access_provider/business_access_provider.dart';
import 'package:digital_munshi/providers/auth_provider/auth_provider.dart';
import 'package:digital_munshi/providers/current_user_provider/current_user_provider.dart';
import 'package:digital_munshi/providers/expense_provider/expense_provider.dart';
import 'package:digital_munshi/providers/participant_provider/participant_provider.dart';
import 'package:digital_munshi/providers/product_provider/product_provider.dart';
import 'package:digital_munshi/providers/sale_provider/sale_provider.dart';
import 'package:digital_munshi/services/business_service.dart';
import 'package:digital_munshi/services/participant_service.dart';
import 'dart:developer' as dev;

import 'package:digital_munshi/services/storage_service.dart';

part 'business_provider.g.dart';

@Riverpod(keepAlive: true)
class BusinessNotifier extends _$BusinessNotifier {
  @override
  Future<List<BusinessModel>> build() async {
    // Watch user state to auto-refresh on logout/login
    final user = ref.watch(currentUserProvider).value;
    if (user == null) return [];

    // 1. Load from Local Cache immediately
    final cache = await BusinessTable.getAllBusinessesFromCache();

    // 2. Silent background sync
    _fetchAndSyncFromCloud(user.uid);

    return cache;
  }

  /// --- CLOUD LOAD PARTIALLY SCOPED MAPS & MERGE ---
  Future<void> _fetchAndSyncFromCloud(String uid) async {
    try {
      // Offline, Firestore answers from its partial cache; skip so nothing
      // is mistaken for a remote deletion.
      if (!await isOnline()) {
        CloudLoads.failed(CloudLoads.businesses);
        return;
      }

      final service = BusinessService(uid: uid);

      // 🔥 STEP A: Ask the service for the business IDs this user belongs to
      final List<String> targetedBusinessIds = await service
          .getParticipantBusinessIds();

      // STEP B: Fetch the actual business profiles matching those IDs.
      // An empty list is still merged so pending local businesses survive.
      final cloud = targetedBusinessIds.isEmpty
          ? <BusinessModel>[]
          : await service.getBusinessesByIds(targetedBusinessIds);

      final localRows = await LocalCacheManager.queryAllRows(
        BusinessTable.tableName,
      );
      final local = localRows.map(BusinessModel.fromJsonDb).toList();

      final result = mergeCloudWithLocal<BusinessModel>(
        cloud: cloud,
        local: local,
        idOf: (b) => b.id,
        isSynced: (b) => b.isSynced,
        isDeleted: (b) => b.isDeleted,
        markSynced: (b) => b.copyWith(isSynced: true),
        sort: (a, b) => b.createdAt.compareTo(a.createdAt),
      );

      // Signed out (or switched account) while fetching: don't write the
      // old account's businesses into a cache that was just cleared.
      if (!_stillSignedInAs(uid)) return;

      // 3. Update SQLite and Riverpod state
      await BusinessTable.saveAllFetchedBusinesses(result.toSave);
      await LocalCacheManager.removeSynced(
        BusinessTable.tableName,
        result.toRemove,
      );
      state = AsyncData(result.visible);
      CloudLoads.done(CloudLoads.businesses);

      // 4. Fire upstream data sync for pending local changes
      syncPending();
    } catch (e) {
      // A fetch cut off by signing out fails with permission-denied; expected.
      if (!_stillSignedInAs(uid)) return;
      CloudLoads.failed(CloudLoads.businesses);
      dev.log(
        "Cloud Participant Workspace Fetch Error: $e",
        name: "BusinessProvider",
      );
    }
  }

  bool _stillSignedInAs(String uid) =>
      ref.read(authControllerProvider).value?.uid == uid;

  /// --- ADD BUSINESS ---
  Future<void> addBusiness(BusinessModel business) async {
    final local = business.copyWith(isSynced: false, isDeleted: false);

    // Optimistic UI update
    final current = state.value ?? [];
    state = AsyncData([local, ...current]);

    await BusinessTable.saveSingleBusiness(local);
    syncPending();
  }

  /// --- UPDATE BUSINESS ---
  Future<void> updateBusiness(BusinessModel updated) async {
    final local = updated.copyWith(isSynced: false);

    state = AsyncData([
      for (final b in state.value ?? [])
        if (b.id == local.id) local else b,
    ]);

    await BusinessTable.saveSingleBusiness(local);
    syncPending();
  }

  /// --- DELETE BUSINESS (Soft) ---
  Future<void> deleteBusiness(String id) async {
    ensureAllowed(
      ref.read(businessAccessProvider(id)).can(Permission.businessDelete),
      'delete this business',
    );
    final current = state.value ?? [];
    final index = current.indexWhere((b) => b.id == id);
    if (index == -1) return;
    final business = current[index];
    final deletedMarker = business.copyWith(isDeleted: true, isSynced: false);

    // Remove from UI immediately
    state = AsyncData(current.where((b) => b.id != id).toList());

    await BusinessTable.saveSingleBusiness(deletedMarker);

    // The business's own data goes with it. Dropping it locally also stops
    // pending sales/products/expenses from being re-uploaded under a
    // business that is being deleted.
    await _dropLocalData(id);

    syncPending();
  }

  /// --- LEAVE BUSINESS (members, not the owner) ---
  /// Removes the signed-in member from the team, then forgets the business
  /// on this device. Online only: leaving must reach the server, or the
  /// business would come back on the next refresh. Throws on failure.
  Future<void> leaveBusiness(String id) async {
    final uid = ref.read(authControllerProvider).value?.uid;
    if (uid == null) throw Exception("Please sign in again.");
    final business = (state.value ?? []).where((b) => b.id == id).firstOrNull;
    if (business == null) return;
    if (business.ownerId == uid) {
      throw Exception("The owner can't leave. Delete the business instead.");
    }
    if (!await isOnline()) {
      throw Exception("You're offline. Connect to leave the business.");
    }

    try {
      await ParticipantService().removeParticipant(businessId: id, userId: uid);
    } catch (e) {
      if (isPermissionDenied(e)) {
        throw Exception("You can't leave this business right now.");
      }
      rethrow;
    }

    state = AsyncData([
      for (final b in state.value ?? <BusinessModel>[])
        if (b.id != id) b,
    ]);
    await BusinessTable.hardDelete(id);
    await _dropLocalData(id);
  }

  /// Forgets a business's products, sales, expenses and team on this device.
  Future<void> _dropLocalData(String id) async {
    await ProductTable.deleteByBusiness(id);
    await SaleTable.deleteByBusiness(id);
    await ExpenseTable.deleteByBusiness(id);
    await ParticipantTable.deleteByBusiness(id);
    ref.invalidate(productProvider(id));
    ref.invalidate(saleProvider(id));
    ref.invalidate(expenseProvider(id));
    ref.invalidate(participantProvider(id));
  }

  /// --- FULL SYNC LOGIC (Storage + Firestore) ---
  Future<void> syncPending() {
    return SyncLock.run('businesses', _syncPending);
  }

  Future<void> _syncPending() async {
    final authUser = ref.read(authControllerProvider).value;
    if (authUser == null) return;
    if (!await isOnline()) return;

    final service = BusinessService(uid: authUser.uid);
    final unsynced = await BusinessTable.getUnsyncedBusinesses();
    var refused = 0;

    for (final b in unsynced) {
      try {
        // --- HANDLE DELETION ---
        if (b.isDeleted) {
          // 1. Delete the business and everything under it from Firestore.
          final success = await service.deleteBusinessData(businessId: b.id);
          if (!success) continue; // Retried on the next sync.

          // 2. Only then the logo, so a failed delete keeps its logo.
          try {
            await StorageService().deleteBusinessLogo(b.id);
          } catch (e) {
            dev.log(
              "Logo delete failed for ${b.id}: $e",
              name: "BusinessProvider",
            );
          }

          // 3. Remove from Local Cache
          await BusinessTable.hardDelete(b.id);
          continue;
        }

        // --- HANDLE UPLOAD/SAVE ---
        String? finalLogoUrl = b.logoPath;
        var keepCloudLogo = false;

        if (b.logoPath != null && !b.logoPath!.startsWith('http')) {
          final file = File(b.logoPath!);
          if (await file.exists()) {
            // 🔥 UPLOAD PATH: businesses/{id}/logo.jpg
            final storageRef = FirebaseStorage.instance
                .ref()
                .child('businesses')
                .child(b.id)
                .child('logo.jpg');

            await storageRef.putFile(file);
            finalLogoUrl = await storageRef.getDownloadURL();
          } else {
            // The picked file is gone (e.g. the picker's cache was cleared).
            // Never upload a path that only meant something on this phone:
            // keep the cloud logo, and pick it up again on the next refresh.
            finalLogoUrl = null;
            keepCloudLogo = true;
          }
        }

        final toSync = b.copyWith(
          logoPath: finalLogoUrl,
          clearLogoPath: finalLogoUrl == null,
        );
        final success = await service.saveBusiness(
          business: toSync,
          keepCloudLogo: keepCloudLogo,
        );

        // Mark synced only if the business wasn't edited during the upload;
        // otherwise the newer edit stays pending and is uploaded next pass.
        if (success &&
            await LocalCacheManager.markSyncedIfUnchanged(
              BusinessTable.tableName,
              b.toJsonDb(),
              alsoSet: {'logoPath': finalLogoUrl},
            )) {
          final synced = toSync.copyWith(
            isSynced: true,
            lastSyncAttempt: DateTime.now(),
          );

          // Update State
          final current = state.value ?? [];
          state = AsyncData([
            for (final item in current)
              if (item.id == synced.id) synced else item,
          ]);
        }
      } catch (e) {
        if (_isRefused(e)) {
          // The server refused it (e.g. access changed since the edit was
          // made): undo locally instead of retrying forever.
          await _restoreFromCloud(service, b);
          refused++;
        } else {
          dev.log("Sync Failed for ${b.id}: $e", name: "BusinessProvider");
        }
      }
    }

    if (refused > 0) {
      AppToast.error(
        refused == 1
            ? "A business change wasn't allowed and was undone."
            : "$refused business changes weren't allowed and were undone.",
      );
    }
  }

  /// Firestore or Storage refused the change: retrying won't help.
  static bool _isRefused(Object e) =>
      isPermissionDenied(e) ||
      (e is FirebaseException &&
          e.plugin == 'firebase_storage' &&
          e.code == 'unauthorized');

  /// Replaces a refused local change with the cloud copy, or drops the
  /// business if the user can't read it (any more).
  Future<void> _restoreFromCloud(
    BusinessService service,
    BusinessModel local,
  ) async {
    final cloud = await service.getBusiness(local.id);
    if (cloud == null) {
      await BusinessTable.hardDelete(local.id);
    } else {
      await BusinessTable.saveSingleBusiness(cloud);
    }
    state = AsyncData([
      for (final item in state.value ?? <BusinessModel>[])
        if (item.id != local.id) item else ?cloud,
    ]);
  }

  /// --- MANUAL REFRESH ---
  Future<void> forceRefresh() async {
    final user = ref.read(currentUserProvider).value;
    if (user == null) return;
    await _fetchAndSyncFromCloud(user.uid);
  }
}

@riverpod
Future<BusinessModel> singleBusiness(Ref ref, String businessId) async {
  List<BusinessModel> businesses = await ref.watch(businessProvider.future);

  BusinessModel buss = businesses.firstWhere(
    (element) => element.id == businessId,
  );

  return buss;
}
