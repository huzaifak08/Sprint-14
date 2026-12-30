import 'package:firebase_core/firebase_core.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:digital_munshi/cache/init_cache.dart';
import 'package:digital_munshi/cache/tables/event_ledger_table.dart';
import 'package:digital_munshi/cache/tables/event_participant_table.dart';
import 'package:digital_munshi/cache/tables/event_transaction_table.dart';
import 'package:digital_munshi/cache/tables/expense_table.dart';
import 'package:digital_munshi/cache/tables/ledger_table.dart';
import 'package:digital_munshi/cache/tables/project_table.dart';
import 'package:digital_munshi/models/event_ledger_model.dart';
import 'package:digital_munshi/models/event_participant_model.dart';
import 'package:digital_munshi/models/event_transaction_model.dart';
import 'package:digital_munshi/models/expense_model.dart';
import 'package:digital_munshi/models/ledger_model.dart';
import 'package:digital_munshi/models/project_model.dart';
import 'package:digital_munshi/permissions/business_access.dart';
import 'package:digital_munshi/permissions/business_role.dart';
import 'package:digital_munshi/providers/business_access_provider/business_access_provider.dart';
import 'package:digital_munshi/providers/event_ledger_provider/event_ledger_provider.dart';
import 'package:digital_munshi/providers/expense_provider/expense_provider.dart';
import 'package:digital_munshi/providers/ledger_provider/ledger_provider.dart';
import 'package:digital_munshi/providers/project_provider/project_provider.dart';

/// A change on this device must stay in the list, also when a sync ends at
/// that very moment and replaces the list with what's in the cache. And it must
/// stay in the cache, also when a sync that began earlier stores its copy.

final _day = DateTime(2026);

// The real lists without the cloud. [show] is what a sync does at its end.

class _Expenses extends ExpenseNotifier {
  @override
  Future<List<ExpenseModel>> build(String businessId) => cached();
  @override
  Future<void> syncPending(String businessId) async {}
  Future<List<ExpenseModel>> cached() =>
      ExpenseTable.getAllExpensesFromCache('b1');
  Future<void> show() async => state = AsyncData(await cached());
}

class _Ledger extends LedgerNotifier {
  @override
  Future<List<LedgerModel>> build() => LedgerTable.getAllLedgersFromCache();
  @override
  Future<void> syncPendingLedgers() async {}
  Future<void> show() async =>
      state = AsyncData(await LedgerTable.getAllLedgersFromCache());
}

class _Projects extends ProjectNotifier {
  @override
  Future<List<ProjectModel>> build() => ProjectTable.getProjects();
  @override
  Future<void> syncPending() async {}
  Future<void> show() async =>
      state = AsyncData(await ProjectTable.getProjects());
}

class _Events extends EventLedgerNotifier {
  @override
  Future<List<EventLedgerModel>> build() => EventLedgerTable.getActiveLedgers();
  @override
  Future<void> syncPendingRecordsToCloud() async {}
  Future<void> show() async =>
      state = AsyncData(await EventLedgerTable.getActiveLedgers());
}

class _Transactions extends ActiveEventTransactions {
  @override
  Future<List<EventTransactionModel>> build(String eventId) =>
      EventTransactionTable.getActiveEventTransactions('e1');
  Future<void> show() async => state = AsyncData(
    await EventTransactionTable.getActiveEventTransactions('e1'),
  );
}

class _Members extends EventParticipantsRoster {
  @override
  Future<List<EventParticipantModel>> build(String eventId) =>
      EventParticipantTable.getParticipantsByEvent('e1');
  Future<void> show() async => state = AsyncData(
    await EventParticipantTable.getParticipantsByEvent('e1'),
  );
}

ExpenseModel _expense(String id, [double amount = 1]) => ExpenseModel(
  id: id,
  businessId: 'b1',
  category: 'Tea',
  amount: amount,
  dateTime: _day,
  recordedById: 'u1',
  isSynced: true,
  isDeleted: false,
);

LedgerModel _entry(String id, [double amount = 1]) => LedgerModel(
  id: id,
  title: 'Lunch',
  amount: amount,
  category: 'Food',
  isIncome: false,
  paymentMethod: 'Cash',
  dateTime: _day,
  isSynced: true,
  isDeleted: false,
);

ProjectModel _project(String id, [String name = 'App']) => ProjectModel(
  id: id,
  appName: name,
  owner: 'Bilal',
  email: 'c@mail.com',
  password: '',
  keystorePassword: '',
  backupCodes: const [],
  createdAt: _day,
  endDate: _day,
  paymentStatus: PaymentStatus.unpaid,
  isSynced: true,
);

EventLedgerModel _event(String id, [String title = 'Trip']) => EventLedgerModel(
  id: id,
  title: title,
  creatorId: 'u1',
  type: 'trip',
  createdAt: _day,
  isSynced: true,
);

EventTransactionModel _transaction(String id, [double amount = 1]) =>
    EventTransactionModel(
      id: id,
      eventId: 'e1',
      paidById: 'm1',
      totalAmount: amount,
      description: 'Hotel',
      category: 'Food',
      transactionDate: _day,
      splitDetails: const {},
      isSynced: true,
    );

EventParticipantModel _member(String id, [String name = 'Bilal']) =>
    EventParticipantModel(
      id: id,
      eventId: 'e1',
      displayName: name,
      joinedAt: _day,
      isSynced: true,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;

  setUpAll(() async {
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
  });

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
    await LedgerTable.saveSingleLedger(_entry('old'));
    await ProjectTable.save(_project('old'));
    await EventLedgerTable.saveSingleLedger(_event('old'));
    await EventTransactionTable.saveSingleTransaction(_transaction('old'));
    await EventParticipantTable.saveParticipant(_member('old'));
    container = ProviderContainer(
      overrides: [
        expenseProvider('b1').overrideWith(_Expenses.new),
        ledgerProvider.overrideWith(_Ledger.new),
        projectProvider.overrideWith(_Projects.new),
        eventLedgerProvider.overrideWith(_Events.new),
        activeEventTransactionsProvider('e1').overrideWith(_Transactions.new),
        eventParticipantsRosterProvider('e1').overrideWith(_Members.new),
        businessAccessProvider('b1').overrideWithValue(
          BusinessAccess(userId: 'u1', role: BusinessRoles.owner),
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await LocalCacheManager.database?.close();
    LocalCacheManager.database = null;
  });

  /// Makes [change] while a sync ends as soon as the list first changes, and
  /// expects the list to hold [expected].
  void check<N, T>(
    String name, {
    required dynamic Function() provider,
    required Future<void> Function(N notifier) change,
    required Object Function(T item) value,
    required List<Object> expected,
  }) => test(name, () async {
    final list = provider();
    await container.read(list.future);
    final dynamic notifier = container.read(list.notifier);
    Future<void>? sync;
    container.listen<AsyncValue<Object?>>(
      list,
      (_, _) => sync ??= notifier.show() as Future<void>,
    );
    await change(notifier as N);
    await sync;
    final shown = (container.read(list) as AsyncValue<Object?>).value;
    expect([
      for (final item in shown! as List<T>) value(item),
    ], unorderedEquals(expected));
  });

  group('expense', () {
    void run(
      String name,
      Future<void> Function(ExpenseNotifier n) change,
      List<Object> expected,
    ) => check<ExpenseNotifier, ExpenseModel>(
      name,
      provider: () => expenseProvider('b1'),
      change: change,
      value: (e) => (e.id, e.amount),
      expected: expected,
    );
    run('added', (n) => n.addExpense(_expense('new')), [
      ('old', 1.0),
      ('new', 1.0),
    ]);
    run('edited', (n) => n.updateExpense(_expense('old', 2)), [('old', 2.0)]);
    run('deleted', (n) => n.deleteExpense('old', 'b1'), []);
  });

  group('ledger entry', () {
    void run(
      String name,
      Future<void> Function(LedgerNotifier n) change,
      List<Object> expected,
    ) => check<LedgerNotifier, LedgerModel>(
      name,
      provider: () => ledgerProvider,
      change: change,
      value: (e) => (e.id, e.amount),
      expected: expected,
    );
    run('added', (n) => n.addLedger(_entry('new')), [
      ('old', 1.0),
      ('new', 1.0),
    ]);
    run('edited', (n) => n.updateLedger(_entry('old', 2)), [('old', 2.0)]);
    run('deleted', (n) => n.deleteLedger('old'), []);
    run('deleted with others', (n) => n.deleteLedgers({'old'}), []);
  });

  group('project', () {
    void run(
      String name,
      Future<void> Function(ProjectNotifier n) change,
      List<Object> expected,
    ) => check<ProjectNotifier, ProjectModel>(
      name,
      provider: () => projectProvider,
      change: change,
      value: (p) => (p.id, p.appName),
      expected: expected,
    );
    run('added', (n) => n.saveProject(_project('new')), [
      ('old', 'App'),
      ('new', 'App'),
    ]);
    run('edited', (n) => n.saveProject(_project('old', 'B')), [('old', 'B')]);
    run('deleted', (n) => n.deleteProject('old'), []);
  });

  group('event', () {
    void run(
      String name,
      Future<void> Function(EventLedgerNotifier n) change,
      List<Object> expected,
    ) => check<EventLedgerNotifier, EventLedgerModel>(
      name,
      provider: () => eventLedgerProvider,
      change: change,
      value: (e) => (e.id, e.title),
      expected: expected,
    );
    run('added', (n) => n.addLedger(_event('new')), [
      ('old', 'Trip'),
      ('new', 'Trip'),
    ]);
    run('edited', (n) => n.updateLedger(_event('old', 'B')), [('old', 'B')]);
    run('deleted', (n) => n.deleteLedger('old'), []);
  });

  group('event entry', () {
    void run(
      String name,
      Future<void> Function(ActiveEventTransactions n) change,
      List<Object> expected,
    ) => check<ActiveEventTransactions, EventTransactionModel>(
      name,
      provider: () => activeEventTransactionsProvider('e1'),
      change: change,
      value: (t) => (t.id, t.totalAmount),
      expected: expected,
    );
    run('added', (n) => n.addTransaction(_transaction('new')), [
      ('old', 1.0),
      ('new', 1.0),
    ]);
    run(
      'added with others',
      (n) => n.addTransactions([_transaction('a'), _transaction('b')]),
      [('old', 1.0), ('a', 1.0), ('b', 1.0)],
    );
    run('edited', (n) => n.updateTransaction(_transaction('old', 2)), [
      ('old', 2.0),
    ]);
    run('deleted', (n) => n.deleteTransaction('old'), []);
  });

  group('event member', () {
    void run(
      String name,
      Future<void> Function(EventParticipantsRoster n) change,
      List<Object> expected,
    ) => check<EventParticipantsRoster, EventParticipantModel>(
      name,
      provider: () => eventParticipantsRosterProvider('e1'),
      change: change,
      value: (p) => (p.id, p.displayName),
      expected: expected,
    );
    run('added', (n) => n.addParticipant(_member('new')), [
      ('old', 'Bilal'),
      ('new', 'Bilal'),
    ]);
    run('renamed', (n) => n.renameParticipant('old', 'B'), [('old', 'B')]);
    run('removed', (n) => n.removeParticipant('old'), []);
  });

  test('a swiped event entry is gone from the list at once', () async {
    final list = activeEventTransactionsProvider('e1');
    await container.read(list.future);
    final deleting = container.read(list.notifier).deleteTransaction('old');
    expect(container.read(list).value, isEmpty);
    await deleting;
  });

  group('a cloud copy read before an edit', () {
    // Each saves an edit and then the older copy from the cloud.
    final edits = <String, Future<Object> Function()>{
      ExpenseTable.tableName: () async {
        await ExpenseTable.saveSingleExpense(
          _expense('old', 2).copyWith(isSynced: false),
        );
        await ExpenseTable.saveAllFetchedExpenses([
          _expense('old'),
          _expense('cloud'),
        ]);
        return [
          for (final e in await ExpenseTable.getAllExpensesFromCache('b1'))
            (e.id, e.amount),
        ];
      },
      LedgerTable.tableName: () async {
        await LedgerTable.saveSingleLedger(
          _entry('old', 2).copyWith(isSynced: false),
        );
        await LedgerTable.saveAllFetchedLedgers([
          _entry('old'),
          _entry('cloud'),
        ]);
        return [
          for (final l in await LedgerTable.getAllLedgersFromCache())
            (l.id, l.amount),
        ];
      },
      EventLedgerTable.tableName: () async {
        await EventLedgerTable.saveSingleLedger(
          _event('old', 'B').copyWith(isSynced: false),
        );
        await EventLedgerTable.saveAllLedgers([_event('old'), _event('cloud')]);
        return [
          for (final e in await EventLedgerTable.getActiveLedgers())
            (e.id, e.title == 'B' ? 2.0 : 1.0),
        ];
      },
      EventTransactionTable.tableName: () async {
        await EventTransactionTable.saveSingleTransaction(
          _transaction('old', 2).copyWith(isSynced: false),
        );
        await EventTransactionTable.saveAllTransactions([
          _transaction('old'),
          _transaction('cloud'),
        ]);
        return [
          for (final t
              in await EventTransactionTable.getActiveEventTransactions('e1'))
            (t.id, t.totalAmount),
        ];
      },
      EventParticipantTable.tableName: () async {
        await EventParticipantTable.saveParticipant(
          _member('old', 'B').copyWith(isSynced: false),
        );
        await EventParticipantTable.saveAllParticipants([
          _member('old'),
          _member('cloud'),
        ]);
        return [
          for (final p in await EventParticipantTable.getParticipantsByEvent(
            'e1',
          ))
            (p.id, p.displayName == 'B' ? 2.0 : 1.0),
        ];
      },
    };
    edits.forEach((table, edit) {
      test("doesn't replace or remove it in $table", () async {
        final expected = unorderedEquals([('old', 2.0), ('cloud', 1.0)]);
        expect(await edit(), expected);
        // The cloud copy is synced, so it goes; the edit stays.
        await LocalCacheManager.removeSynced(table, ['old', 'cloud']);
        final left = await LocalCacheManager.queryAllRows(table);
        expect(left.map((r) => r['id']), ['old']);
      });
    });

    test('works on every table with changes to upload', () async {
      final db = await LocalCacheManager.getDatabase();
      final tables = [
        for (final t in await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'table'",
        ))
          t['name'] as String,
      ];
      for (final table in tables) {
        final columns = await db.rawQuery('PRAGMA table_info($table)');
        final names = {for (final c in columns) c['name']};
        if (!names.containsAll({'id', 'isSynced'})) continue;
        Map<String, Object?> row(int synced, String text) => {
          for (final c in columns)
            c['name'] as String: switch (c['name']) {
              'id' => 'x',
              'isSynced' => synced,
              _ => c['type'] == 'TEXT' ? text : 0,
            },
        };
        final edit = row(0, 'edit');
        await db.insert(table, edit);
        await LocalCacheManager.saveFromCloud(table, [row(1, 'cloud')]);
        final kept = await db.query(table, where: "id = 'x'");
        expect(kept, [edit], reason: table);
      }
    });
  });

  test('a failed upload keeps an edit made meanwhile', () async {
    await LedgerTable.saveSingleLedger(
      _entry('old', 2).copyWith(isSynced: false),
    );
    await LocalCacheManager.markSyncFailed(LedgerTable.tableName, 'old');
    final left = await LedgerTable.getUnsyncedLedgers();
    expect(left.single.amount, 2);
    expect(left.single.lastSyncAttempt, isNotNull);
  });
}
