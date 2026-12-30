import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:digital_munshi/cache/sync/cloud_loads.dart';
import 'package:digital_munshi/cache/init_cache.dart';
import 'package:digital_munshi/cache/sync/sync_merge.dart';
import 'package:digital_munshi/cache/sync/sync_utils.dart';
import 'package:digital_munshi/cache/tables/expense_table.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/providers/auth_provider/auth_provider.dart';
import 'package:digital_munshi/models/expense_model.dart';
import 'package:digital_munshi/permissions/permission.dart';
import 'package:digital_munshi/permissions/permission_denied.dart';
import 'package:digital_munshi/providers/business_access_provider/business_access_provider.dart';
import 'package:digital_munshi/services/expense_service.dart';
import 'dart:developer' as dev;

part 'expense_provider.g.dart';

@Riverpod(keepAlive: true)
class ExpenseNotifier extends _$ExpenseNotifier {
  @override
  Future<List<ExpenseModel>> build(String businessId) async {
    // Rebuild on login/logout so another account's data is never shown.
    final user = ref.watch(authControllerProvider).value;
    if (user == null) return [];

    // 1. Load from Local Cache immediately for fast UI response
    final cache = await ExpenseTable.getAllExpensesFromCache(businessId);

    // 2. Trigger silent background sync from cloud
    _fetchAndSyncFromCloud(businessId);

    return cache;
  }

  /// --- 1. Cloud Fetch & Merge ---
  Future<void> _fetchAndSyncFromCloud(String businessId) async {
    try {
      // Offline, Firestore answers from its partial cache; skip so nothing
      // is mistaken for a remote deletion.
      if (!await isOnline()) {
        CloudLoads.failed(CloudLoads.expenses(businessId));
        return;
      }

      // Push pending local changes first so the fetch reflects them.
      await syncPending(businessId);

      final cloud = await ExpenseService(
        businessId: businessId,
      ).getAllExpenses();

      final localRows = await LocalCacheManager.queryAllRows(
        ExpenseTable.tableName,
        where: 'businessId = ?',
        whereArgs: [businessId],
      );
      final local = localRows.map(ExpenseModel.fromJsonDb).toList();

      final result = mergeCloudWithLocal<ExpenseModel>(
        cloud: cloud,
        local: local,
        idOf: (e) => e.id,
        isSynced: (e) => e.isSynced,
        isDeleted: (e) => e.isDeleted,
        markSynced: (e) => e.copyWith(isSynced: true),
        sort: (a, b) => b.dateTime.compareTo(a.dateTime),
      );

      await ExpenseTable.saveAllFetchedExpenses(result.toSave);
      await LocalCacheManager.removeSynced(
        ExpenseTable.tableName,
        result.toRemove,
      );
      // Not result.visible: something may have been added since it was read.
      state = AsyncData(await ExpenseTable.getAllExpensesFromCache(businessId));
      CloudLoads.done(CloudLoads.expenses(businessId));
    } catch (e) {
      CloudLoads.failed(CloudLoads.expenses(businessId));
      dev.log("Cloud Expense Fetch Error: $e", name: "ExpenseProvider");
    }
  }

  /// --- 2. Add Expense ---
  Future<void> addExpense(ExpenseModel expense) async {
    ensureAllowed(
      ref
          .read(businessAccessProvider(expense.businessId))
          .can(Permission.expensesCreate),
      'add expenses',
    );
    final now = DateTime.now();
    final local = expense.copyWith(
      isSynced: false,
      isDeleted: false,
      recordedAt: expense.recordedAt ?? now,
      updatedAt: now,
    );

    // Saved before the state update, here and below: a sync that ends in
    // between shows what's in the cache, and would undo this in the list.
    await ExpenseTable.saveSingleExpense(local);
    state = AsyncData([local, ...?state.value?.where((e) => e.id != local.id)]);

    syncPending(expense.businessId);
  }

  /// --- 3. Update Expense ---
  Future<void> updateExpense(ExpenseModel updated) async {
    ensureAllowed(
      ref
          .read(businessAccessProvider(updated.businessId))
          .can(Permission.expensesEdit),
      'edit expenses',
    );
    final local = updated.copyWith(isSynced: false, updatedAt: DateTime.now());

    await ExpenseTable.saveSingleExpense(local);
    state = AsyncData([
      for (final e in state.value ?? [])
        if (e.id == local.id) local else e,
    ]);

    syncPending(updated.businessId);
  }

  /// --- 4. Delete Expense (Soft Delete) ---
  Future<void> deleteExpense(String id, String businessId) async {
    final current = state.value ?? [];
    final index = current.indexWhere((e) => e.id == id);
    if (index == -1) return;
    final expense = current[index];
    ensureAllowed(
      ref.read(businessAccessProvider(businessId)).canDeleteExpense(expense),
      'delete this expense',
    );
    final deletedMarker = expense.copyWith(
      isDeleted: true,
      isSynced: false,
      updatedAt: DateTime.now(),
    );

    await ExpenseTable.saveSingleExpense(deletedMarker);
    state = AsyncData([
      for (final e in state.value ?? [])
        if (e.id != id) e,
    ]);

    syncPending(businessId);
  }

  /// --- 5. Background Sync Logic ---
  Future<void> syncPending(String businessId) {
    return SyncLock.run('expenses_$businessId', () => _syncPending(businessId));
  }

  Future<void> _syncPending(String businessId) async {
    if (!await isOnline()) return;

    final service = ExpenseService(businessId: businessId);
    // Only this business's rows: uploading another business's expenses here
    // would write them into the wrong Firestore collection.
    final unsynced = (await ExpenseTable.getUnsyncedExpenses())
        .where((e) => e.businessId == businessId)
        .toList();
    var refused = 0;

    for (final e in unsynced) {
      try {
        if (e.isDeleted) {
          final success = await service.deleteExpenseData(expenseId: e.id);
          if (success) await ExpenseTable.hardDelete(e.id);
          continue;
        }

        final newerCloud = await service.saveExpense(expense: e);
        final unchanged = await LocalCacheManager.markSyncedIfUnchanged(
          ExpenseTable.tableName,
          e.toJsonDb(),
        );
        if (newerCloud != null && unchanged) {
          // Another device edited it more recently: keep their version.
          await ExpenseTable.saveSingleExpense(
            newerCloud.copyWith(isSynced: true),
          );
        }
      } catch (err) {
        if (isPermissionDenied(err)) {
          // The server refused it (e.g. deleting after the day ended):
          // undo locally instead of retrying forever.
          final cloud = await service.getExpense(e.id);
          if (cloud == null) {
            await ExpenseTable.hardDelete(e.id);
          } else {
            await ExpenseTable.saveSingleExpense(
              cloud.copyWith(isSynced: true),
            );
          }
          refused++;
        } else {
          dev.log(
            "Sync failed for expense ${e.id}: $err",
            name: "ExpenseProvider",
          );
        }
      }
    }

    if (refused > 0) {
      AppToast.error(
        refused == 1
            ? "An expense change wasn't allowed and was undone."
            : "$refused expense changes weren't allowed and were undone.",
      );
    }

    if (unsynced.isNotEmpty) {
      state = AsyncData(await ExpenseTable.getAllExpensesFromCache(businessId));
    }
  }

  /// --- 6. Totals & Reports ---
  /// Helper to get the total sum of expenses currently in state
  double getTotalExpenses() {
    final list = state.value ?? [];
    return list.fold(0, (sum, item) => sum + item.amount);
  }
}
