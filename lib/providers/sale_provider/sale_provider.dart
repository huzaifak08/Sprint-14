import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:digital_munshi/cache/sync/cloud_loads.dart';
import 'package:digital_munshi/cache/init_cache.dart';
import 'package:digital_munshi/cache/sync/sync_merge.dart';
import 'package:digital_munshi/cache/sync/sync_utils.dart';
import 'package:digital_munshi/cache/tables/product_table.dart';
import 'package:digital_munshi/cache/tables/sale_table.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/models/sale_model.dart';
import 'package:digital_munshi/permissions/permission.dart';
import 'package:digital_munshi/permissions/permission_denied.dart';
import 'package:digital_munshi/providers/business_access_provider/business_access_provider.dart';
import 'package:digital_munshi/providers/current_user_provider/current_user_provider.dart';
import 'package:digital_munshi/providers/product_provider/product_provider.dart';
import 'package:digital_munshi/services/sale_service.dart';
import 'dart:developer' as dev;

part 'sale_provider.g.dart';

@Riverpod(keepAlive: true)
class SaleNotifier extends _$SaleNotifier {
  @override
  FutureOr<List<SaleModel>> build(String businessId) async {
    // Watches the user to reset state on logout/login
    final userState = ref.watch(currentUserProvider);
    if (userState.value == null) return [];

    // Phase 1: Load from cache immediately during initialization
    final cache = await SaleTable.getBusinessSalesFromCache(businessId);

    // Phase 2: Fire and forget the cloud sync so it doesn't block the UI
    _performSilentCloudSync(businessId);

    return cache;
  }

  /// 1. Primary Load Logic (Used for manual refreshes or initial trigger)
  Future<void> loadSales(String businessId) async {
    // Phase 1: Immediate Cache Delivery
    try {
      final cache = await SaleTable.getBusinessSalesFromCache(businessId);
      state = AsyncValue.data(cache);
      dev.log("UI updated with local cache", name: "SaleProvider");
    } catch (e, stack) {
      dev.log("Cache Read Error: $e", name: "SaleProvider");
      state = AsyncValue.error(e, stack);
      return;
    }

    // Phase 2: Silent Cloud Sync
    _performSilentCloudSync(businessId);
  }

  /// Full refresh: push pending changes, then download every sale.
  /// Only runs on open / manual refresh; edits just push their own change.
  Future<void> _performSilentCloudSync(String businessId) async {
    final user = ref.read(currentUserProvider).value;
    if (user == null) return;

    try {
      if (!await isOnline()) {
        CloudLoads.failed(CloudLoads.sales(businessId));
        return;
      }

      // 1. Push local changes first so the fetch already contains them.
      await syncPending(businessId);

      // 2. Fetch fresh cloud data
      final cloudSales = await SaleService(uid: user.uid).getBusinessSales(
        businessId,
        includeFinancials: ref
            .read(businessAccessProvider(businessId))
            .can(Permission.salesViewProfit),
      );

      // 3. Merge with every local row (incl. unsynced / soft-deleted) so the
      //    cloud copy never overwrites changes that haven't been uploaded.
      final localRows = await LocalCacheManager.queryAllRows(
        SaleTable.tableName,
        where: 'businessId = ?',
        whereArgs: [businessId],
      );
      final local = localRows.map(SaleModel.fromJsonDb).toList();

      final result = mergeCloudWithLocal<SaleModel>(
        cloud: cloudSales,
        local: local,
        idOf: (s) => s.id,
        isSynced: (s) => s.isSynced,
        isDeleted: (s) => s.isDeleted,
        // A cloud sale's stock use is already in the cloud stock figures.
        markSynced: (s) =>
            s.copyWith(isSynced: true, syncedStock: s.stockEffects),
        sort: (a, b) => b.dateTime.compareTo(a.dateTime),
      );

      await SaleTable.saveAllSales(result.toSave);
      await LocalCacheManager.removeSynced(
        SaleTable.tableName,
        result.toRemove,
      );

      // Not result.visible: something may have changed since it was read.
      state = AsyncValue.data(
        await SaleTable.getBusinessSalesFromCache(businessId),
      );
      CloudLoads.done(CloudLoads.sales(businessId));
    } catch (e) {
      CloudLoads.failed(CloudLoads.sales(businessId));
      dev.log("Silent Cloud Sync Failed: $e", name: "SaleProvider");
    }
  }

  /// 2. Record Sale (Optimistic)
  Future<void> recordSale(SaleModel sale) async {
    ensureAllowed(
      ref
          .read(businessAccessProvider(sale.businessId))
          .can(Permission.salesCreate),
      'record sales',
    );
    final now = DateTime.now();
    final local = sale.copyWith(
      isSynced: false,
      isDeleted: false,
      recordedAt: sale.recordedAt ?? now,
      updatedAt: now,
    );

    // Saved before the state update so stock figures (which read the
    // cache when sales change) already include this sale.
    await SaleTable.saveSingleSale(local);
    state = AsyncData([local, ...?state.value]);

    syncPending(sale.businessId);
  }

  /// 3. Update Sale (Optimistic)
  Future<void> updateSale(SaleModel updatedSale) async {
    ensureAllowed(
      ref
          .read(businessAccessProvider(updatedSale.businessId))
          .can(Permission.salesEdit),
      'edit sales',
    );
    final local = updatedSale.copyWith(
      isSynced: false,
      updatedAt: DateTime.now(),
      syncedStock: await _storedSyncedStock(updatedSale.id),
    );

    await SaleTable.saveSaleKeepingSyncedStock(local);
    state = AsyncData([
      for (final s in state.value ?? <SaleModel>[])
        if (s.id == local.id) local else s,
    ]);

    syncPending(local.businessId);
  }

  /// 4. Delete Sale (Optimistic Soft Delete)
  Future<void> deleteSale(String saleId, String businessId) async {
    final currentSales = state.value ?? [];
    final index = currentSales.indexWhere((s) => s.id == saleId);
    if (index == -1) return;
    ensureAllowed(
      ref
          .read(businessAccessProvider(businessId))
          .canDeleteSale(currentSales[index]),
      'delete this sale',
    );
    final deletedMarker = currentSales[index].copyWith(
      isDeleted: true,
      isSynced: false,
      updatedAt: DateTime.now(),
      syncedStock: await _storedSyncedStock(saleId),
    );

    await SaleTable.saveSaleKeepingSyncedStock(deletedMarker);
    state = AsyncData(currentSales.where((s) => s.id != saleId).toList());

    syncPending(businessId);
  }

  /// Deletes every sale in [saleIds] the user may delete (soft delete, one
  /// upload pass for all). Returns how many were deleted; the rest are
  /// left untouched.
  Future<int> deleteSales(Set<String> saleIds, String businessId) async {
    final access = ref.read(businessAccessProvider(businessId));
    final current = state.value ?? [];
    final now = DateTime.now();
    final deleted = <String>{};

    for (final sale in current) {
      if (!saleIds.contains(sale.id) || !access.canDeleteSale(sale)) continue;
      await SaleTable.saveSaleKeepingSyncedStock(
        sale.copyWith(
          isDeleted: true,
          isSynced: false,
          updatedAt: now,
          syncedStock: await _storedSyncedStock(sale.id),
        ),
      );
      deleted.add(sale.id);
    }
    if (deleted.isEmpty) return 0;

    state = AsyncData([
      for (final s in current)
        if (!deleted.contains(s.id)) s,
    ]);
    syncPending(businessId);
    return deleted.length;
  }

  /// Replaces a refused local change with the cloud copy, or drops it if
  /// the sale never reached the cloud.
  Future<void> _restoreFromCloud(SaleService service, SaleModel local) async {
    final cloud = await service.getSale(local.businessId, local.id);
    if (cloud == null) {
      await SaleTable.hardDelete(local.id);
    } else {
      // Keep cost data we had locally; the cloud copy carries none.
      await SaleTable.saveSingleSale(
        cloud.copyWith(
          profit: local.profit,
          items: cloud.items.isEmpty ? local.items : null,
          isSynced: true,
          syncedStock: cloud.stockEffects,
        ),
      );
    }
  }

  /// The cloud stock use recorded in the cache for [saleId]. The copy held
  /// by a screen may be older than a sync that finished meanwhile, so it
  /// must not overwrite this.
  Future<Map<String, double>> _storedSyncedStock(String saleId) async {
    final rows = await LocalCacheManager.queryAllRows(
      SaleTable.tableName,
      where: 'id = ?',
      whereArgs: [saleId],
    );
    if (rows.isEmpty) return const {};
    return SaleModel.fromJsonDb(rows.first).syncedStock;
  }

  /// 5. Background Sync Engine
  Future<void> syncPending(String businessId) {
    return SyncLock.run('sales_$businessId', () => _syncPending(businessId));
  }

  Future<void> _syncPending(String businessId) async {
    final user = ref.read(currentUserProvider).value;
    if (user == null || !await isOnline()) return;

    final unsynced = await SaleTable.getUnsyncedSalesByBusiness(businessId);
    if (unsynced.isEmpty) return;

    // Products first: a product created offline must exist in the cloud
    // before a sale can take stock from it.
    await ref
        .read(productProvider(businessId).notifier)
        .syncPending(businessId);

    final service = SaleService(uid: user.uid);
    var stockChanged = false;
    var refused = 0;

    for (final s in unsynced) {
      try {
        final result = await service.syncSale(s);

        if (!result.applied) {
          // Another device edited this sale more recently: keep its version,
          // unless the user changed the sale again meanwhile.
          final cloud = result.newerCloudSale!;
          if (await LocalCacheManager.markSyncedIfUnchanged(
            SaleTable.tableName,
            s.toJsonDb(),
            ignore: const {'syncedStock'},
          )) {
            await SaleTable.saveSingleSale(
              cloud.copyWith(isSynced: true, syncedStock: cloud.stockEffects),
            );
          }
          continue;
        }

        if (result.stockDelta.isNotEmpty) {
          await ProductTable.applyServerStockUse(result.stockDelta);
          stockChanged = true;
        }

        if (s.isDeleted) {
          await SaleTable.hardDelete(s.id);
        } else {
          // The cloud now has this sale's stock use, whatever happens next.
          await SaleTable.setSyncedStock(s.id, result.syncedStock);
          await LocalCacheManager.markSyncedIfUnchanged(
            SaleTable.tableName,
            s.toJsonDb(),
            ignore: const {'syncedStock'},
          );
        }
      } catch (e) {
        if (isPermissionDenied(e)) {
          // The server refused it (e.g. deleting own sale after the day
          // ended, or access removed): undo locally instead of retrying.
          await _restoreFromCloud(service, s);
          refused++;
        } else {
          dev.log("Sale Sync Failed: $e", name: "SaleProvider");
        }
      }
    }

    if (refused > 0) {
      AppToast.error(
        refused == 1
            ? "A sale change wasn't allowed and was undone."
            : "$refused sale changes weren't allowed and were undone.",
      );
    }

    state = AsyncData(await SaleTable.getBusinessSalesFromCache(businessId));
    if (stockChanged) {
      await ref
          .read(productProvider(businessId).notifier)
          .reloadFromCache(businessId);
    }
  }
}
