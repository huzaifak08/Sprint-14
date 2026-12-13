import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart'
    show ProviderListenableSelect;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:digital_munshi/cache/init_cache.dart';
import 'package:digital_munshi/cache/sync/sync_merge.dart';
import 'package:digital_munshi/cache/sync/sync_utils.dart';
import 'package:digital_munshi/cache/tables/participant_table.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/models/participant_model.dart';
import 'package:digital_munshi/permissions/business_role.dart';
import 'package:digital_munshi/permissions/permission.dart';
import 'package:digital_munshi/permissions/permission_denied.dart';
import 'package:digital_munshi/permissions/permission_grant.dart';
import 'package:digital_munshi/providers/business_access_provider/business_access_provider.dart';
import 'package:digital_munshi/providers/auth_provider/auth_provider.dart';
import 'package:digital_munshi/services/participant_service.dart';
import 'dart:developer' as dev;

part 'participant_provider.g.dart';

// 🔥 Added the parameter to the build method to make it a Family Provider
@Riverpod(keepAlive: true)
class ParticipantNotifier extends _$ParticipantNotifier {
  final ParticipantService _participantService = ParticipantService();
  StreamSubscription<List<ParticipantModel>>? _streamSubscription;

  @override
  FutureOr<List<ParticipantModel>> build(String businessId) async {
    // Automatically tear down live streams when the UI completely stops watching this specific businessId scope
    ref.onDispose(() => _streamSubscription?.cancel());
    // Signed out (see AuthController._endSession): rebuilding cancels the
    // stream above, and nothing listens until someone signs in again.
    final uid = ref.watch(authControllerProvider.select((s) => s.value?.uid));
    if (uid == null) return const [];

    // Initialize Cache-First Data Engine for the passed parameter
    return await _initParticipants(businessId);
  }

  /// --- CACHE-FIRST INITIALIZER ---
  Future<List<ParticipantModel>> _initParticipants(String businessId) async {
    final localList = await ParticipantTable.getBusinessParticipants(
      businessId: businessId,
    );

    if (localList.isNotEmpty) {
      dev.log(
        "Participants Cache Hit for $businessId. Streaming cloud in background.",
        name: "ParticipantProvider",
      );
      _startCloudStreaming(businessId);
      return localList;
    }

    dev.log(
      "Participants Cache Empty for $businessId. Bootstrapping data from Cloud.",
      name: "ParticipantProvider",
    );
    _startCloudStreaming(businessId);

    return [];
  }

  /// --- REAL-TIME CLOUD STREAM PIPELINE ---
  void _startCloudStreaming(String businessId) {
    _streamSubscription?.cancel();

    _streamSubscription = _participantService
        .streamBusinessParticipants(businessId)
        .listen(
          (cloudList) async {
            final localRows = await LocalCacheManager.queryAllRows(
              ParticipantTable.tableName,
              where: 'businessId = ?',
              whereArgs: [businessId],
            );
            final local = localRows.map(ParticipantModel.fromJsonDb).toList();

            // Role/status changes made offline stay visible until uploaded.
            final result = mergeCloudWithLocal<ParticipantModel>(
              cloud: cloudList,
              local: local,
              idOf: (p) => p.id,
              isSynced: (p) => p.isSynced,
              isDeleted: (p) => p.isDeleted,
              markSynced: (p) => p.copyWith(isSynced: true),
              pruneMissing: false,
            );

            await ParticipantTable.saveAllFetchedParticipants(result.toSave);
            state = AsyncData(result.visible);
          },
          onError: (error) {
            dev.log(
              "Cloud Participant Stream broken for $businessId: $error",
              name: "ParticipantProvider",
            );
          },
        );
  }

  /// --- MUTATION: INVITE TEAM MEMBER ---
  /// Sends [userId] a pending invite as [role]; it shows in the roster as
  /// pending at once (from the live stream).
  Future<void> inviteUser({
    required String businessId,
    required String ownerId,
    required String userId,
    required String role,
  }) async {
    final me = ref.read(authControllerProvider).value?.uid;
    if (me == null) throw Exception("Please sign in again.");
    final access = ref.read(businessAccessProvider(businessId));
    ensureAllowed(
      access.can(Permission.teamInvite) &&
          access.assignableRoles.any(
            (r) => r.id == BusinessRoles.normalizeId(role),
          ),
      'invite people as this role',
    );
    await _participantService.inviteUser(
      businessId: businessId,
      ownerId: ownerId,
      inviterId: me,
      userId: userId,
      role: role,
    );
  }

  /// --- MUTATION: WITHDRAW A PENDING OR DECLINED INVITE ---
  /// Online only: an invite that isn't there yet can't be withdrawn later.
  Future<void> withdrawInvite({
    required String businessId,
    required String userId,
  }) async {
    final member = _member(userId);
    final access = ref.read(businessAccessProvider(businessId));
    ensureAllowed(
      member != null &&
          !member.hasJoined &&
          access.can(Permission.teamInvite) &&
          access.rank > (member.businessRole?.rank ?? 0),
      'withdraw this invite',
    );
    await _participantService.removeParticipant(
      businessId: businessId,
      userId: userId,
    );
    final current = state.value ?? [];
    state = AsyncData(current.where((p) => p.userId != userId).toList());
    await ParticipantTable.hardDeleteParticipant("${businessId}_$userId");
  }

  /// --- MUTATION: GIVE / TAKE BACK AN EXTRA PERMISSION ---
  /// Gives [permission] to [userId] until [expiresAt] (null = for good).
  /// Shows at once; uploads now or on the next sync if offline.
  Future<void> grantPermission({
    required String businessId,
    required String userId,
    required Permission permission,
    DateTime? expiresAt,
  }) async {
    final member = _member(userId);
    if (member == null) return;
    final access = ref.read(businessAccessProvider(businessId));
    ensureAllowed(
      member.hasJoined && access.canGrant(permission, member.businessRole),
      'give this permission',
    );
    if (expiresAt != null && !expiresAt.isAfter(DateTime.now())) {
      throw ArgumentError('The end time must be in the future.');
    }
    await _changeGrant(
      member,
      permission,
      PermissionGrant(
        permission: permission,
        grantedBy: access.userId,
        grantedAt: DateTime.now(),
        expiresAt: expiresAt,
      ),
    );
  }

  /// Takes [permission] back from [userId] (also clears an expired one).
  Future<void> revokePermission({
    required String businessId,
    required String userId,
    required Permission permission,
  }) async {
    final member = _member(userId);
    if (member == null || !member.grants.containsKey(permission)) return;
    ensureAllowed(
      ref
          .read(businessAccessProvider(businessId))
          .canRevokeFrom(member.businessRole),
      'take back permissions',
    );
    await _changeGrant(member, permission, null);
  }

  /// Suspending, restoring, changing the role of or removing a member needs
  /// team.manage and a higher rank than theirs.
  void _ensureCanManage(String businessId, ParticipantModel member) =>
      ensureAllowed(
        ref
            .read(businessAccessProvider(businessId))
            .canManageMember(member.businessRole),
        'manage this member',
      );

  ParticipantModel? _member(String userId) =>
      (state.value ?? const []).where((p) => p.userId == userId).firstOrNull;

  Future<void> _changeGrant(
    ParticipantModel member,
    Permission permission,
    PermissionGrant? grant,
  ) async {
    final grants = {...member.grants};
    grant == null ? grants.remove(permission) : grants[permission] = grant;
    final modified = member.copyWith(
      grants: grants,
      isSynced: false,
      lastSyncAttempt: DateTime.now(),
    );
    final list = [...?state.value];
    final i = list.indexWhere((p) => p.id == member.id);
    if (i != -1) list[i] = modified;
    state = AsyncData(list);
    await ParticipantTable.saveParticipant(modified);

    try {
      await _participantService.setGrant(
        businessId: member.businessId,
        userId: member.userId,
        permission: permission,
        grant: grant,
      );
      // Only mark synced if nothing else changed meanwhile.
      await LocalCacheManager.markSyncedIfUnchanged(
        ParticipantTable.tableName,
        modified.toJsonDb(),
      );
    } catch (e) {
      if (isPermissionDenied(e)) {
        await _restoreFromCloud(modified);
        rethrow;
      }
      dev.log("Grant change saved offline: $e", name: "ParticipantProvider");
    }
  }

  /// Replaces a refused local change with the cloud copy.
  Future<void> _restoreFromCloud(ParticipantModel local) async {
    final cloud = await _participantService.fetchPermissions(
      businessId: local.businessId,
      userId: local.userId,
    );
    if (cloud == null) {
      await ParticipantTable.hardDeleteParticipant(local.id);
    } else {
      await ParticipantTable.saveParticipant(cloud);
    }
    final list = [...?state.value];
    final i = list.indexWhere((p) => p.id == local.id);
    if (i != -1) {
      cloud == null ? list.removeAt(i) : list[i] = cloud;
    } else if (cloud != null && cloud.businessId == businessId) {
      // A refused removal: the member was already taken off the screen.
      list.add(cloud);
    }
    state = AsyncData(list);
  }

  /// The server refused a team change made on this device: show the cloud
  /// copy again and say so, instead of retrying it forever.
  Future<void> _undoRefused(ParticipantModel local) async {
    await _restoreFromCloud(local);
    AppToast.error("That team change wasn't allowed and was undone.");
  }

  /// --- MUTATION: TOGGLE ACCESS STATUS (LOCK / SUSPEND) ---
  Future<void> toggleStaffAccess({
    required String businessId,
    required String userId,
    required bool isActive,
  }) async {
    final currentList = state.value ?? [];
    final targetIndex = currentList.indexWhere((p) => p.userId == userId);
    if (targetIndex == -1) return;

    final originalParticipant = currentList[targetIndex];
    _ensureCanManage(businessId, originalParticipant);
    final modifiedParticipant = originalParticipant.copyWith(
      isActive: isActive,
      isSynced: false,
      lastSyncAttempt: DateTime.now(),
    );

    // 1. Optimistic Cache Update
    final updatedList = [...currentList];
    updatedList[targetIndex] = modifiedParticipant;
    state = AsyncData(updatedList);
    await ParticipantTable.saveParticipant(modifiedParticipant);

    try {
      // 2. Dispatch payload to Cloud
      await _participantService.toggleParticipantStatus(
        businessId: businessId,
        userId: userId,
        isActive: isActive,
      );

      await LocalCacheManager.markSyncedIfUnchanged(
        ParticipantTable.tableName,
        modifiedParticipant.toJsonDb(),
      );
    } catch (e) {
      if (isPermissionDenied(e)) {
        await _undoRefused(modifiedParticipant);
        return;
      }
      dev.log("Failed updating status online, cached offline: $e");
    }
  }

  /// --- MUTATION: CHANGE PRIVILEGES / ROLES ---
  Future<void> updateStaffRole({
    required String businessId,
    required String userId,
    required String newRole,
  }) async {
    final currentList = state.value ?? [];
    final targetIndex = currentList.indexWhere((p) => p.userId == userId);
    if (targetIndex == -1) return;

    final originalParticipant = currentList[targetIndex];
    _ensureCanManage(businessId, originalParticipant);
    ensureAllowed(
      ref
          .read(businessAccessProvider(businessId))
          .assignableRoles
          .any((r) => r.id == BusinessRoles.normalizeId(newRole)),
      'give this role',
    );
    final modifiedParticipant = originalParticipant.copyWith(
      role: newRole,
      isSynced: false,
      lastSyncAttempt: DateTime.now(),
    );

    // 1. Optimistic Update
    final updatedList = [...currentList];
    updatedList[targetIndex] = modifiedParticipant;
    state = AsyncData(updatedList);
    await ParticipantTable.saveParticipant(modifiedParticipant);

    try {
      // 2. Sync to Cloud
      await _participantService.changeParticipantRole(
        businessId: businessId,
        userId: userId,
        newRole: newRole,
      );

      await LocalCacheManager.markSyncedIfUnchanged(
        ParticipantTable.tableName,
        modifiedParticipant.toJsonDb(),
      );
    } catch (e) {
      if (isPermissionDenied(e)) {
        await _undoRefused(modifiedParticipant);
        return;
      }
      dev.log("Failed updating role online, cached offline: $e");
    }
  }

  /// --- MUTATION: REMOVE PARTICIPANT (OFFBOARD) ---
  Future<void> removeStaff({
    required String businessId,
    required String userId,
  }) async {
    final currentList = state.value ?? [];
    final targetIndex = currentList.indexWhere((p) => p.userId == userId);
    if (targetIndex == -1) return;

    final targetParticipant = currentList[targetIndex];
    _ensureCanManage(businessId, targetParticipant);

    // 1. Optimistic Delete from View
    final updatedList = [...currentList]..removeAt(targetIndex);
    state = AsyncData(updatedList);

    // Flag local DB as soft-deleted for async reconciliation
    final deletedRecord = targetParticipant.copyWith(
      isDeleted: true,
      isSynced: false,
    );
    await ParticipantTable.saveParticipant(deletedRecord);

    try {
      // 2. Run Firestore array extraction workflow
      await _participantService.removeParticipant(
        businessId: businessId,
        userId: userId,
      );

      // 3. Purge data completely from device on success
      await ParticipantTable.hardDeleteParticipant(targetParticipant.id);
    } catch (e) {
      if (isPermissionDenied(e)) {
        await _undoRefused(deletedRecord);
        return;
      }
      dev.log("Offboarding failed network pass. Flagged for async retry: $e");
    }
  }

  /// --- BACKSTAGE CORE ENGINE: SYNC ALL PENDING MODIFICATIONS ---
  Future<void> syncPendingParticipants() {
    return SyncLock.run('participants', _syncPendingParticipants);
  }

  Future<void> _syncPendingParticipants() async {
    if (!await isOnline()) return;
    dev.log(
      "Running background synchronization for participants ledger...",
      name: "ParticipantProvider",
    );

    final unsyncedList = await ParticipantTable.getUnsyncedParticipants();
    if (unsyncedList.isEmpty) return;

    for (var participant in unsyncedList) {
      try {
        if (participant.isDeleted) {
          await _participantService.removeParticipant(
            businessId: participant.businessId,
            userId: participant.userId,
          );
          await ParticipantTable.hardDeleteParticipant(participant.id);
        } else {
          await _participantService.toggleParticipantStatus(
            businessId: participant.businessId,
            userId: participant.userId,
            isActive: participant.isActive,
          );
          await _participantService.changeParticipantRole(
            businessId: participant.businessId,
            userId: participant.userId,
            newRole: participant.role,
          );
          await _participantService.replaceGrants(
            businessId: participant.businessId,
            userId: participant.userId,
            grants: participant.grants,
          );

          await LocalCacheManager.markSyncedIfUnchanged(
            ParticipantTable.tableName,
            participant.toJsonDb(),
          );
        }
      } catch (e) {
        if (isPermissionDenied(e)) {
          // Not allowed (any more): drop the local change.
          await _undoRefused(participant);
          continue;
        }
        dev.log(
          "Sync sequence failed for transaction ID [${participant.id}]: $e",
        );
        await ParticipantTable.saveParticipant(
          participant.copyWith(lastSyncAttempt: DateTime.now()),
        );
      }
    }
  }
}

@riverpod
FutureOr<ParticipantModel?> currentParticipantRole(
  Ref ref,
  String businessId,
) async {
  // 1. Get the current logged-in user's UID
  final user = ref.watch(authControllerProvider).value;
  if (user == null || businessId.isEmpty) return null;

  // 2. Query your SQLite cache instantly using the composite fields
  return await ParticipantTable.getSpecificParticipant(
    businessId: businessId,
    userId: user.uid,
  );
}
