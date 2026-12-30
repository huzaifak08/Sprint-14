import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:digital_munshi/cache/init_cache.dart';
import 'package:digital_munshi/cache/tables/expense_table.dart';
import 'package:digital_munshi/models/expense_model.dart';
import 'package:digital_munshi/permissions/business_access.dart';
import 'package:digital_munshi/permissions/business_role.dart';
import 'package:digital_munshi/providers/business_access_provider/business_access_provider.dart';
import 'package:digital_munshi/providers/expense_provider/expense_provider.dart';

/// Without the cloud.
class _Expenses extends ExpenseNotifier {
  @override
  Future<List<ExpenseModel>> build(String businessId) =>
      ExpenseTable.getAllExpensesFromCache(businessId);

  @override
  Future<void> syncPending(String businessId) async {}
}

ExpenseModel _expense(String id, {double amount = 100}) => ExpenseModel(
  id: id,
  businessId: 'b1',
  category: 'Tea',
  amount: amount,
  dateTime: DateTime(2026, 1, 1),
  recordedById: 'u1',
  isSynced: true,
  isDeleted: false,
);

void main() {
  late ProviderContainer container;
  final provider = expenseProvider('b1');

  setUp(() async {
    LocalCacheManager.database = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 1,
        singleInstance: false,
        onCreate: (db, _) => LocalCacheManager.createTables(db),
      ),
    );
    await ExpenseTable.saveSingleExpense(_expense('old'));
    container = ProviderContainer(
      overrides: [
        provider.overrideWith(_Expenses.new),
        businessAccessProvider('b1').overrideWithValue(
          BusinessAccess(userId: 'u1', role: BusinessRoles.owner),
        ),
      ],
    );
    await container.read(provider.future);
  });

  tearDown(() async {
    container.dispose();
    await LocalCacheManager.database?.close();
    LocalCacheManager.database = null;
  });

  /// What an upload that ends as soon as the list changes would show: it
  /// replaces the list with what's in the cache.
  Future<List<ExpenseModel>> listAfterUpload(
    Future<void> Function(ExpenseNotifier notifier) change,
  ) async {
    Future<List<ExpenseModel>>? cached;
    container.listen(provider, (_, _) {
      cached ??= ExpenseTable.getAllExpensesFromCache('b1');
    });
    await change(container.read(provider.notifier));
    final shown = container.read(provider).value!;
    final afterUpload = await cached!;
    expect(
      {for (final e in afterUpload) e.id: e.amount},
      {for (final e in shown) e.id: e.amount},
    );
    return afterUpload;
  }

  test('an upload that ends now keeps a new expense in the list', () async {
    final list = await listAfterUpload((n) => n.addExpense(_expense('new')));
    expect(list.map((e) => e.id), unorderedEquals(['old', 'new']));
  });

  test('an upload that ends now keeps an edit', () async {
    final list = await listAfterUpload(
      (n) => n.updateExpense(_expense('old', amount: 250)),
    );
    expect(list.single.amount, 250);
  });

  test("an upload that ends now doesn't bring back a deleted one", () async {
    final list = await listAfterUpload((n) => n.deleteExpense('old', 'b1'));
    expect(list, isEmpty);
  });
}
