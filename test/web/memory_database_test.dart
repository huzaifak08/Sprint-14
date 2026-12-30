import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:digital_munshi/cache/init_cache.dart';
import 'package:digital_munshi/cache/tables/event_ledger_table.dart';
import 'package:digital_munshi/cache/tables/event_participant_table.dart';
import 'package:digital_munshi/cache/tables/expense_table.dart';
import 'package:digital_munshi/cache/tables/ledger_table.dart';
import 'package:digital_munshi/cache/tables/participant_table.dart';
import 'package:digital_munshi/cache/tables/savings_entry_table.dart';
import 'package:digital_munshi/cache/tables/settlement_milestone_table.dart';
import 'package:digital_munshi/models/event_ledger_model.dart';
import 'package:digital_munshi/models/event_participant_model.dart';
import 'package:digital_munshi/models/event_transaction_model.dart';
import 'package:digital_munshi/models/expense_model.dart';
import 'package:digital_munshi/models/ledger_model.dart';
import 'package:digital_munshi/models/notification_model.dart';
import 'package:digital_munshi/models/participant_model.dart';
import 'package:digital_munshi/models/project_model.dart';
import 'package:digital_munshi/models/savings_entry_model.dart';
import 'package:digital_munshi/models/settlement_milestone_model.dart';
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
  'event_participants',
  'settlement_milestones',
  'app_settings',
  'event_savings_entries',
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
      await LocalCacheManager.removeSynced('sales', ['s8', 'nope']);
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
  test('ledger and expenses', () async {
    LedgerModel entry(int i, {bool synced = true, bool deleted = false}) =>
        LedgerModel(
          id: 'l$i',
          title: 'Entry $i',
          amount: i * 10.5,
          category: 'Food',
          isIncome: i.isEven,
          note: i == 2 ? 'note' : null,
          paymentMethod: 'Cash',
          dateTime: DateTime(2026, 5, 10 - i),
          isSynced: synced,
          isDeleted: deleted,
        );
    ExpenseModel expense(int i, {bool synced = true, bool deleted = false}) =>
        ExpenseModel(
          id: 'x$i',
          businessId: i == 4 ? 'b2' : 'b1',
          category: 'Tea',
          amount: i * 10,
          dateTime: DateTime(2026, 5, 10 - i),
          recordedById: 'u1',
          isSynced: synced,
          isDeleted: deleted,
        );
    await _same(() async {
      await LedgerTable.saveAllFetchedLedgers([
        for (var i = 0; i < 5; i++) entry(i),
      ]);
      await LedgerTable.saveSingleLedger(entry(1, synced: false));
      await LedgerTable.saveSingleLedger(
        entry(2, synced: false, deleted: true),
      );
      await LedgerTable.hardDelete('l3');
      await ExpenseTable.saveAllFetchedExpenses([
        for (var i = 0; i < 5; i++) expense(i),
      ]);
      await ExpenseTable.saveSingleExpense(expense(1, synced: false));
      await ExpenseTable.saveSingleExpense(
        expense(2, synced: false, deleted: true),
      );
      await ExpenseTable.hardDelete('x3');
      return [
        for (final l in await LedgerTable.getAllLedgersFromCache()) l.id,
        for (final l in await LedgerTable.getUnsyncedLedgers()) l.toMap(),
        (await LedgerTable.getSingleLedgerById('l1'))?.toMap(),
        (await LedgerTable.getSingleLedgerById('l2'))?.id,
        for (final e in await ExpenseTable.getAllExpensesFromCache('b1')) e.id,
        for (final e in await ExpenseTable.getUnsyncedExpenses()) e.id,
        await LocalCacheManager.hasUnsyncedData(),
      ];
    });
  });

  test('events with people, entries, savings and settlements', () async {
    final day = DateTime(2026, 5, 10);
    EventLedgerModel event(int i, {bool synced = true, bool deleted = false}) =>
        EventLedgerModel(
          id: 'e$i',
          title: 'Trip $i',
          creatorId: 'u1',
          type: 'trip',
          createdAt: day.add(Duration(days: i)),
          isSynced: synced,
          isDeleted: deleted,
        );
    EventParticipantModel person(
      int i, {
      bool active = true,
      bool synced = true,
    }) => EventParticipantModel(
      id: 'p$i',
      eventId: 'e1',
      userId: i == 0 ? 'u1' : null,
      displayName: 'Person $i',
      isActive: active,
      joinedAt: day.add(Duration(days: i)),
      isSynced: synced,
      isDeleted: false,
    );
    EventTransactionModel spent(
      int i, {
      bool synced = true,
      bool deleted = false,
    }) => EventTransactionModel(
      id: 't$i',
      eventId: 'e1',
      paidById: 'p${i % 2}',
      totalAmount: 100.0 * i,
      description: 'Entry $i',
      category: ['Food', 'Fuel'][i % 2],
      transactionDate: day.subtract(Duration(days: i)),
      milestoneId: i > 3 ? 'm1' : null,
      splitDetails: {'p0': 50.0 * i, 'p1': 50.0 * i},
      isSynced: synced,
      isDeleted: deleted,
    );
    SavingsEntryModel plan(int i, {bool synced = true, bool deleted = false}) =>
        SavingsEntryModel(
          id: 's$i',
          eventId: 'e2',
          createdById: 'u1',
          title: 'Bill $i',
          amount: 10.0 * i,
          dueDate: i == 0 ? null : day.add(Duration(days: i)),
          reminderDaysBefore: i.isEven ? 2 : null,
          repeat: SavingsRepeat.monthly,
          isDone: i == 3,
          createdAt: day,
          isSynced: synced,
          isDeleted: deleted,
        );
    SettlementMilestoneModel settled(int i, {bool synced = true}) =>
        SettlementMilestoneModel(
          id: 'm$i',
          eventId: 'e1',
          settledByUserId: 'u1',
          settledAt: day.add(Duration(days: i)),
          totalPoolSpent: 500,
          settlementSummary: const [],
          isSynced: synced,
        );
    await _same(() async {
      await EventLedgerTable.saveAllLedgers([
        for (var i = 0; i < 4; i++) event(i),
      ]);
      await EventLedgerTable.saveSingleLedger(event(1, synced: false));
      await EventLedgerTable.saveSingleLedger(
        event(3, synced: false, deleted: true),
      );
      await EventLedgerTable.hardDelete('e0');
      await EventParticipantTable.saveAllParticipants([
        for (var i = 0; i < 4; i++) person(i),
      ]);
      await EventParticipantTable.saveParticipant(
        person(2, active: false, synced: false),
      );
      await EventParticipantTable.hardDelete('p3');
      await EventTransactionTable.saveAllTransactions([
        for (var i = 0; i < 6; i++) spent(i),
      ]);
      await EventTransactionTable.saveSingleTransaction(
        spent(1, synced: false),
      );
      await EventTransactionTable.saveSingleTransaction(
        spent(2, synced: false, deleted: true),
      );
      await EventTransactionTable.hardDelete('t3');
      await SavingsEntryTable.saveAll([for (var i = 0; i < 6; i++) plan(i)]);
      await SavingsEntryTable.save(plan(1, synced: false));
      await SavingsEntryTable.save(plan(2, synced: false, deleted: true));
      await SavingsEntryTable.hardDelete('s5');
      await SettlementMilestoneTable.saveAllMilestones([
        settled(1),
        settled(2),
      ]);
      await SettlementMilestoneTable.saveSingleMilestone(
        settled(3, synced: false),
      );
      await SettlementMilestoneTable.hardDelete('m2');
      return [
        for (final e in await EventLedgerTable.getActiveLedgers()) e.id,
        for (final e in await EventLedgerTable.getUnsyncedLedgers()) e.id,
        for (final p in await EventParticipantTable.getParticipantsByEvent(
          'e1',
        ))
          p.toMap(),
        for (final p in await EventParticipantTable.getUnsyncedParticipants())
          p.id,
        for (final t in await EventTransactionTable.getActiveEventTransactions(
          'e1',
        ))
          t.toMap(),
        for (final t in await EventTransactionTable.getTransactionsByMilestone(
          'm1',
        ))
          t.id,
        for (final t in await EventTransactionTable.getUnsyncedTransactions())
          t.id,
        await EventTransactionTable.getDistinctCategoriesInLedger('e1'),
        for (final s in await SavingsEntryTable.getByEvent('e2')) s.id,
        for (final s in await SavingsEntryTable.getAllRowsByEvent('e2')) s.id,
        for (final s in await SavingsEntryTable.getWithReminders()) s.id,
        for (final s in await SavingsEntryTable.getUnsynced()) s.id,
        for (final m in await SettlementMilestoneTable.getMilestonesByEvent(
          'e1',
        ))
          m.id,
        for (final m in await SettlementMilestoneTable.getUnsyncedMilestones())
          m.id,
      ];
    });
  });

  test('team, notifications and projects', () async {
    ParticipantModel member(int i, {bool active = true, bool synced = true}) =>
        ParticipantModel(
          id: 'm$i',
          businessId: i == 3 ? 'b2' : 'b1',
          userId: 'u$i',
          role: i == 0 ? 'owner' : 'salesman',
          isActive: active,
          assignedAt: DateTime(2026, 1, 1 + i),
          isSynced: synced,
          isDeleted: false,
        );
    NotificationModel note(int i, {bool read = false, bool synced = true}) =>
        NotificationModel(
          id: 'n$i',
          userId: 'u1',
          businessId: i.isEven ? 'b1' : null,
          type: 'team.invite',
          title: 'Note $i',
          body: 'Body',
          data: {'status': 'pending', 'n': i},
          createdAt: DateTime(2026, 1, 1 + i),
          isRead: read,
          isSynced: synced,
        );
    ProjectModel project(int i, {bool synced = true, bool deleted = false}) =>
        ProjectModel(
          id: 'p$i',
          appName: 'App $i',
          owner: 'Bilal',
          amountPkr: 100 * i,
          email: 'a@mail.com',
          password: 'x',
          keystorePassword: 'y',
          backupCodes: const ['1'],
          createdAt: DateTime(2026, 1, 1 + i),
          endDate: DateTime(2026, 2),
          paymentStatus: PaymentStatus.unpaid,
          isSynced: synced,
          isDeleted: deleted,
        );
    await _same(() async {
      await ParticipantTable.saveAllFetchedParticipants([
        for (var i = 0; i < 4; i++) member(i),
      ]);
      await ParticipantTable.saveParticipant(
        member(1, active: false, synced: false),
      );
      await ParticipantTable.hardDeleteParticipant('m2');
      await ParticipantTable.deleteByBusiness('b2');
      await NotificationTable.saveAllFetchedNotifications([
        for (var i = 0; i < 5; i++) note(i),
      ]);
      await NotificationTable.saveNotification(
        note(1, read: true, synced: false),
      );
      await NotificationTable.hardDeleteNotification('n2');
      await ProjectTable.saveFromCloud([
        for (var i = 0; i < 4; i++) project(i),
      ]);
      await ProjectTable.save(project(1, synced: false));
      await ProjectTable.save(project(2, synced: false, deleted: true));
      // A cloud copy must not replace what isn't uploaded yet.
      await ProjectTable.saveFromCloud([project(1), project(2), project(4)]);
      await LocalCacheManager.removeSynced(ProjectTable.tableName, [
        'p0',
        'p1',
      ]);
      await ProjectTable.hardDelete('p3');
      return [
        for (final p in await ParticipantTable.getBusinessParticipants(
          businessId: 'b1',
        ))
          p.id,
        for (final p in await ParticipantTable.getBusinessParticipants(
          businessId: 'b1',
          onlyActive: true,
        ))
          p.id,
        (await ParticipantTable.getSpecificParticipant(
          businessId: 'b1',
          userId: 'u1',
        ))?.id,
        for (final p in await ParticipantTable.getUnsyncedParticipants()) p.id,
        for (final n in await NotificationTable.getUserNotifications(
          userId: 'u1',
        ))
          n.id,
        for (final n in await NotificationTable.getUserNotifications(
          userId: 'u1',
          businessId: 'b1',
        ))
          n.id,
        await NotificationTable.getUnreadCount('u1'),
        for (final n in await NotificationTable.getUnsyncedNotifications())
          n.id,
        for (final p in await ProjectTable.getProjects()) p.toMap().toString(),
        for (final p in await ProjectTable.getAllRows()) p.id,
        for (final p in await ProjectTable.getUnsynced()) p.id,
        await ProjectTable.hasUnsynced(),
      ];
    });
  });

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
