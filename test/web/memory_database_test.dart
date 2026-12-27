import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:digital_munshi/cache/init_cache.dart';
import 'package:digital_munshi/cache/tables/event_transaction_table.dart';
import 'package:digital_munshi/cache/tables/notification_table.dart';
import 'package:digital_munshi/cache/tables/product_table.dart';
import 'package:digital_munshi/cache/tables/project_table.dart';
import 'package:digital_munshi/cache/tables/sale_table.dart';
import 'package:digital_munshi/cache/tables/settings_table.dart';
import 'package:digital_munshi/models/app_settings_model.dart';
import 'package:digital_munshi/models/product_model.dart';
import 'package:digital_munshi/models/sale_model.dart';
import 'package:digital_munshi/web/storage/memory_database.dart';

/// Every check runs on real SQLite and on the web storage and compares them.

const _tables = [
  'products', 'sales', 'expenses', 'participants', 'businesses', //
  'notifications', 'ledgers', 'event_transactions', 'event_ledgers',
  'event_participants', 'settlement_milestones', 'app_settings',
];

Future<Database> _sqlite() => databaseFactoryFfi.openDatabase(
  inMemoryDatabasePath,
  options: OpenDatabaseOptions(
    version: 1,
    singleInstance: false,
    onCreate: (db, _) => LocalCacheManager.createTables(db),
  ),
);

Future<Database> _memory() async {
  final db = MemoryDatabase();
  await LocalCacheManager.createTables(db);
  return db;
}

/// Runs [action] on both and expects the same result and the same rows.
Future<void> _same(Future<Object?> Function() action) async {
  final results = <Object?>[];
  final contents = <Object?>[];
  for (final open in [_sqlite, _memory]) {
    final db = await open();
    LocalCacheManager.database = db;
    results.add(await action());
    contents.add({
      for (final t in [..._tables, ProjectTable.tableName])
        t: await db.query(t),
    });
    await db.close();
  }
  LocalCacheManager.database = null;
  expect(results[1], results[0]);
  expect(contents[1], contents[0]);
}

ProductModel _product(String id, {bool synced = true, double stock = 5}) =>
    ProductModel(
      id: id,
      businessId: 'b1',
      title: 'Shirt $id',
      isTheya: id.hashCode.isEven,
      classification: 'Fixed',
      retailPrice: 100,
      msrpPrice: 150.5,
      unitType: 'Piece',
      currentStock: stock,
      isSynced: synced,
      isDeleted: false,
    );

SaleModel _sale(String id, int day, {bool synced = true}) => SaleModel(
  id: id,
  businessId: day.isEven ? 'b1' : 'b2',
  productIds: const ['p1'],
  productTitles: const ["Ali's shirt"],
  soldAtPrice: 500,
  profit: 120.25,
  quantity: 1,
  measurement: 1,
  dateTime: DateTime(2026, 1, day),
  isSynced: synced,
  isDeleted: false,
);

void main() {
  setUpAll(sqfliteFfiInit);

  test('products: saves, stock changes and lookups', () async {
    await _same(() async {
      await ProductTable.saveAllProducts([
        for (var i = 0; i < 6; i++) _product('p$i', synced: i != 3),
      ]);
      await ProductTable.setCloudStock({'p1': 9, 'missing': 3});
      await ProductTable.applyServerStockUse({'p2': 1.5, 'p3': -2});
      await ProductTable.addStockAdjustment(
        productId: 'p4',
        delta: 7,
        adjustmentId: 'a1',
      );
      await ProductTable.settleStockAdjustment(
        productId: 'p4',
        adjustmentId: 'a1',
        uploadedDelta: 3,
      );
      // Not marked synced while an adjustment is pending.
      await ProductTable.saveProductKeepingStock(_product('p4', stock: 99));
      await ProductTable.saveProductKeepingStock(_product('new'));
      await ProductTable.saveSingleProduct(_product('p0', stock: 1));
      await ProductTable.hardDelete('p5');
      return [
        for (final p in await ProductTable.getAllProducts('b1')) p.toJsonDb(),
        for (final p in await ProductTable.getProductsByPlacement('b1', true))
          p.id,
        for (final p in await ProductTable.getUnsyncedProductsByBusiness('b1'))
          p.id,
        (await ProductTable.getById('nope'))?.id,
      ];
    });
  });

  test('sales: order, sync marks and deletes', () async {
    await _same(() async {
      await SaleTable.saveAllSales([
        for (final day in [4, 2, 8, 3, 6]) _sale('s$day', day, synced: day > 3),
      ]);
      await SaleTable.setSyncedStock('s2', {'p1': 2});
      await SaleTable.saveSaleKeepingSyncedStock(_sale('s2', 2, synced: false));
      final unsynced = await LocalCacheManager.queryAllRows(
        'sales',
        where: 'id = ?',
        whereArgs: ['s2'],
      );
      final pending = await LocalCacheManager.hasUnsyncedData();
      final edited = {...unsynced.first, 'soldAtPrice': 1.0};
      final kept = await LocalCacheManager.markSyncedIfUnchanged(
        'sales',
        edited,
      );
      await LocalCacheManager.deleteByIds('sales', ['s8', 'nope']);
      await SaleTable.deleteByBusiness('b2');
      return [
        for (final s in await SaleTable.getBusinessSalesFromCache('b1')) s.id,
        (await SaleTable.getPendingRows('b1')).length,
        pending,
        kept,
      ];
    });
  });

  test('marking synced clears the pending flag', () async {
    await _same(() async {
      await SaleTable.saveSingleSale(_sale('s2', 2, synced: false));
      final row = (await LocalCacheManager.queryAllRows('sales')).first;
      // lastSyncAttempt is the current time, so compare around it.
      final done = await LocalCacheManager.markSyncedIfUnchanged('sales', row);
      final pending = await LocalCacheManager.hasUnsyncedData();
      await SaleTable.clearAllSales();
      return [done, pending];
    });
  });

  test('settings, counts and wiping', () async {
    await _same(() async {
      await SettingsTable.saveSettings(
        const AppSettingsModel(glass: true, defaultBusinessId: 'b1'),
      );
      await SaleTable.saveSingleSale(_sale('s2', 2));
      final unread = await NotificationTable.getUnreadCount(
        'u1',
        businessId: 'b1',
      );
      final categories =
          await EventTransactionTable.getDistinctCategoriesInLedger('e1');
      await LocalCacheManager.deleteAllCacheData();
      final settings = await SettingsTable.getSettings();
      return [
        unread,
        categories,
        await ProjectTable.hasUnsynced(),
        settings.glass,
        settings.defaultBusinessId,
      ];
    });
  });

  // Every condition the table classes use, on random rows (with nulls).
  test('conditions give the same rows as SQLite', () async {
    final random = Random(5);
    String pick(List<String> of) => of[random.nextInt(of.length)];
    final rows = [
      for (var i = 0; i < 120; i++)
        {
          'id': 'n$i',
          'businessId': random.nextInt(3) == 0 ? null : pick(['b1', 'b2']),
          'a': random.nextInt(3) == 0 ? null : random.nextInt(4),
          'r': random.nextInt(4) == 0 ? null : random.nextInt(9) - 4.5,
          'createdAt': '2026-01-${10 + random.nextInt(15)}',
        },
    ];
    const conditions = <(String, List<Object?>)>[
      ('id = ?', ['n7']),
      ('id = ? AND a = 1', ['n7']),
      ('id = ? OR a = 1', ['n7']),
      ('(id = ? OR a = 1) AND businessId IS NULL', ['n7']),
      ('businessId = ? AND a = ?', ['b1', 2]),
      ('a = 1 AND (businessId = ? OR businessId IS NULL)', ['b2']),
      ('a = 0 OR a = ? AND businessId = ?', [3, 'b1']),
      ('businessId IS NOT NULL AND a != ?', [1]),
      ('a >= ? AND a < 3', [1]),
      ('ABS(r) < 0.6', []),
      ("businessId != 'b1'", []),
      ('businessId = ?', [null]),
    ];
    final found = <Object?>[];
    for (final db in [
      await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(singleInstance: false),
      ),
      MemoryDatabase(),
    ]) {
      await db.execute(
        'CREATE TABLE IF NOT EXISTS t (id TEXT PRIMARY KEY, businessId TEXT, '
        "a INTEGER, r REAL, createdAt TEXT NOT NULL, k TEXT DEFAULT 'x')",
      );
      final batch = db.batch();
      for (final row in rows) {
        batch.insert('t', row);
      }
      await batch.commit(noResult: true);
      await db.insert(
        't',
        rows[3],
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await db.insert('t', {
        ...rows[4],
        'a': 77,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      found.add([
        for (final (where, args) in conditions)
          await db.query(
            't',
            where: where,
            // Null arguments aren't allowed by sqflite; use a literal.
            whereArgs: args.contains(null) ? ['-'] : args,
            orderBy: 'createdAt DESC, id',
          ),
        await db.query('t', orderBy: 'businessId, a DESC, id', limit: 40),
        await db.query(
          't',
          columns: ['id'],
          orderBy: 'id',
          offset: 5,
          limit: 9,
        ),
      ]);
      await db.close();
    }
    expect(found[1], found[0]);
  });

  test('a failed batch or transaction changes nothing', () async {
    final db = await _memory();
    await db.insert('products', _product('p1').toJsonDb());
    final batch = db.batch()
      ..insert('products', _product('p2').toJsonDb())
      ..insert('products', _product('p1').toJsonDb()); // already there
    await expectLater(batch.commit(), throwsStateError);
    await expectLater(
      db.transaction((txn) async {
        final inner = txn.batch()..delete('products');
        await inner.commit();
        throw StateError('stop');
      }),
      throwsStateError,
    );
    expect([for (final r in await db.query('products')) r['id']], ['p1']);
  });

  test('unknown SQL throws instead of guessing', () async {
    final db = await _memory();
    await db.insert('products', _product('p1').toJsonDb());
    for (final where in [
      'id IN (?)',
      'nope = 1',
      "title LIKE 'a%'",
      'id = 5',
      'LENGTH(id) = 2',
    ]) {
      await expectLater(
        () => db.query('products', where: where, whereArgs: ['p1']),
        throwsUnsupportedError,
        reason: where,
      );
    }
    await expectLater(
      () => db.insert('products', {'id': 'x', 'nope': 1}),
      throwsUnsupportedError,
    );
    await expectLater(() => db.rawQuery('PRAGMA x'), throwsUnsupportedError);
  });

  test('a reset empties it', () async {
    await resetWebStorage();
    await ProductTable.saveSingleProduct(_product('p1'));
    await resetWebStorage();
    expect(await ProductTable.getAllProducts('b1'), isEmpty);
    LocalCacheManager.database = null;
  });
}
