import 'dart:developer' as dev;
import 'package:digital_munshi/cache/tables/business_table.dart';
import 'package:digital_munshi/cache/tables/event_ledger_table.dart';
import 'package:digital_munshi/cache/tables/event_participant_table.dart';
import 'package:digital_munshi/cache/tables/event_transaction_table.dart';
import 'package:digital_munshi/cache/tables/expense_table.dart';
import 'package:digital_munshi/cache/tables/ledger_table.dart';
import 'package:digital_munshi/cache/tables/notification_table.dart';
import 'package:digital_munshi/cache/tables/participant_table.dart';
import 'package:digital_munshi/cache/tables/product_table.dart';
import 'package:digital_munshi/cache/tables/project_table.dart';
import 'package:digital_munshi/cache/tables/sale_table.dart';
import 'package:digital_munshi/cache/tables/savings_entry_table.dart';
import 'package:digital_munshi/cache/tables/settings_table.dart';
import 'package:digital_munshi/cache/tables/settlement_milestone_table.dart';
import 'package:digital_munshi/cache/tables/user_table.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';

class LocalCacheManager {
  static Database? database;

  static Future<Database> getDatabase() async {
    if (database != null) {
      return database!;
    }

    database = await initDatabase();
    return database!;
  }

  static Future<Database> initDatabase() async {
    final documentsDirectory = await getDatabasesPath();
    final path = join(documentsDirectory, 'digital_munshi.db');
    dev.log("Cache Path: $path");

    return openDatabase(
      path,
      version: 27, // Increment version number when schema changes
      onCreate: (db, version) => createTables(db),
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 14) {
          dev.log(
            "Migration started from v$oldVersion to v$newVersion. Flushing cache...",
          );

          // 1. Get all table names existing in the DB
          final tables = await db.rawQuery(
            "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%';",
          );

          // 2. Drop every table to clear the slate
          for (var table in tables) {
            final tableName = table['name'].toString();
            await db.execute("DROP TABLE IF EXISTS $tableName");
          }

          // 3. Re-run onCreate logic to build all tables with the NEW schema
          await LedgerTable.createTable(db);
          await UserTable.createTable(db);
          await BusinessTable.createTable(db);
          await ProductTable.createTable(db);
          await SaleTable.createTable(db);
          await ExpenseTable.createTable(db);
          await SettingsTable.createTable(db);
          await EventLedgerTable.createTable(db);
          await EventParticipantTable.createTable(db);
          await EventTransactionTable.createTable(db);
          await SettlementMilestoneTable.createTable(db);

          dev.log("Cache flushed and tables rebuilt successfully.");
        }

        if (oldVersion < 15) {
          await ParticipantTable.createTable(db);
          dev.log("v15- Particpant Table created");
        }

        if (oldVersion < 16) {
          await NotificationTable.createTable(db);
          dev.log("v16- Particpant Table created");
        }

        if (oldVersion < 17) {
          await EventLedgerTable.createTable(db);
          await EventParticipantTable.createTable(db);
          await EventTransactionTable.createTable(db);
          await SettlementMilestoneTable.createTable(db);

          dev.log("v17- Event Ledger tables created");
        }

        // New Changes Here:
        if (oldVersion < 18) {
          await db.execute(
            'ALTER TABLE ${EventTransactionTable.tableName} ADD COLUMN isFundDeposit INTEGER NOT NULL DEFAULT 0',
          );
          await db.execute(
            'ALTER TABLE ${EventTransactionTable.tableName} ADD COLUMN paidFromPool INTEGER NOT NULL DEFAULT 0',
          );
          dev.log(
            "v18- Added isFundDeposit and paidFromPool columns to event_transactions",
          );
        }

        if (oldVersion < 19) {
          await SaleTable.migrateV19(db);
          await ProductTable.migrateV19(db);
          await ExpenseTable.migrateV19(db);
          dev.log("v19- Sale items, stock tracking and business indexes");
        }

        if (oldVersion < 20) {
          await ProjectTable.createTable(db);
          dev.log("v20- Projects table created");
        }

        if (oldVersion < 21) {
          await BusinessTable.migrateV21(db);
          dev.log("v21- Business settings column added");
        }

        if (oldVersion < 22) {
          await SaleTable.migrateV22(db);
          await ExpenseTable.migrateV22(db);
          await ParticipantTable.migrateV22(db);
          dev.log("v22- recordedAt on sales/expenses, member grants");
        }

        if (oldVersion < 23) {
          await ParticipantTable.migrateV23(db);
          await NotificationTable.migrateV23(db);
          dev.log("v23- invite status, typed notifications");
        }

        if (oldVersion < 24) {
          await EventLedgerTable.migrateV24(db);
          await SavingsEntryTable.createTable(db);
          dev.log("v24- event kinds, Savings Planner entries");
        }

        if (oldVersion < 25) {
          await ProjectTable.migrateV25(db);
          dev.log("v25- project steps removed");
        }

        if (oldVersion < 26) {
          await ProjectTable.migrateV26(db);
          dev.log("v26- project stages, amount and package name");
        }

        if (oldVersion < 27) {
          await ProjectTable.migrateV27(db);
          dev.log("v27- project releases");
        }
      },
    );
  }

  /// Creates every table with the current schema (new installs, and each
  /// visit on web).
  static Future<void> createTables(Database db) async {
    await ProjectTable.createTable(db);
    await LedgerTable.createTable(db);
    await UserTable.createTable(db);
    await BusinessTable.createTable(db);
    await ProductTable.createTable(db);
    await SaleTable.createTable(db);
    await ExpenseTable.createTable(db);
    await ParticipantTable.createTable(db);
    await NotificationTable.createTable(db);
    await SettingsTable.createTable(db);
    await EventLedgerTable.createTable(db);
    await EventParticipantTable.createTable(db);
    await EventTransactionTable.createTable(db);
    await SettlementMilestoneTable.createTable(db);
    await SavingsEntryTable.createTable(db);
  }

  /// Adds [column] to [table] unless it already exists (tables rebuilt by an
  /// older migration step may already have it).
  static Future<void> addColumnIfMissing(
    Database db,
    String table,
    String column,
    String definition,
  ) async {
    final info = await db.rawQuery('PRAGMA table_info($table)');
    if (info.any((c) => c['name'] == column)) return;
    await db.execute('ALTER TABLE $table ADD COLUMN $column $definition');
  }

  /// Returns every row of [table] matching [where], including unsynced and
  /// soft-deleted rows. Used by the sync merge.
  static Future<List<Map<String, Object?>>> queryAllRows(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    final db = await getDatabase();
    return db.query(table, where: where, whereArgs: whereArgs);
  }

  /// Marks a row as synced ONLY if it still matches what was uploaded.
  ///
  /// If the user edited the row while its upload was in flight, the row is
  /// left unsynced so the newer version is uploaded on the next pass.
  /// (Previously the sync wrote the uploaded copy back, silently replacing
  /// the edit with the old values both locally and, later, in the cloud.)
  ///
  /// Columns in [ignore] are not compared (use it for columns the sync itself
  /// rewrites, like a stock mirror). [alsoSet] is written in the same update
  /// when the row is marked synced (e.g. a local logo path replaced by its
  /// uploaded URL).
  static Future<bool> markSyncedIfUnchanged(
    String table,
    Map<String, Object?> uploadedRow, {
    String idColumn = 'id',
    Set<String> ignore = const {},
    Map<String, Object?> alsoSet = const {},
  }) async {
    final db = await getDatabase();
    final id = uploadedRow[idColumn];
    final rows = await db.query(
      table,
      where: '$idColumn = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return false;
    final current = rows.first;
    for (final entry in uploadedRow.entries) {
      if (entry.key == 'isSynced' || entry.key == 'lastSyncAttempt') continue;
      if (ignore.contains(entry.key)) continue;
      if ('${current[entry.key]}' != '${entry.value}') return false;
    }
    await db.update(
      table,
      {
        ...alsoSet,
        'isSynced': 1,
        'lastSyncAttempt': DateTime.now().toIso8601String(),
      },
      where: '$idColumn = ?',
      whereArgs: [id],
    );
    return true;
  }

  /// Notes that the upload of a row failed. Nothing else of the row changes,
  /// so an edit made during the upload stays and goes up on the next pass.
  static Future<void> markSyncFailed(String table, String id) async {
    final db = await getDatabase();
    await db.update(
      table,
      {'lastSyncAttempt': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Writes cloud copies ([rows]) without ever replacing a row that has
  /// pending local changes, even one edited after the merge was computed:
  /// the update only touches synced rows and the insert skips existing ones.
  static Future<void> saveFromCloud(
    String table,
    List<Map<String, Object?>> rows,
  ) async {
    if (rows.isEmpty) return;
    final db = await getDatabase();
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final row in rows) {
        batch.update(
          table,
          row,
          where: 'id = ? AND isSynced = 1',
          whereArgs: [row['id']],
        );
        batch.insert(table, row, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      await batch.commit(noResult: true);
    });
  }

  /// Removes rows that were deleted in the cloud. Only synced ones, so a row
  /// edited locally in the meantime survives (and is uploaded again).
  static Future<void> removeSynced(String table, List<String> ids) async {
    if (ids.isEmpty) return;
    final db = await getDatabase();
    final batch = db.batch();
    for (final id in ids) {
      batch.delete(table, where: 'id = ? AND isSynced = 1', whereArgs: [id]);
    }
    await batch.commit(noResult: true);
  }

  /// Tables that hold user data with an `isSynced` flag.
  static const List<String> _syncedTables = [
    'ledgers',
    'businesses',
    'products',
    'sales',
    'expenses',
    'participants',
    'notifications',
    'event_ledgers',
    'event_participants',
    'event_transactions',
    'settlement_milestones',
    ProjectTable.tableName,
    SavingsEntryTable.tableName,
  ];

  /// True if any table still has changes that haven't reached the cloud.
  static Future<bool> hasUnsyncedData() async {
    final db = await getDatabase();
    final existing = (await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table'",
    )).map((t) => t['name'].toString()).toSet();

    for (final table in _syncedTables) {
      if (!existing.contains(table)) continue;
      final count = Sqflite.firstIntValue(
        await db.rawQuery('SELECT COUNT(*) FROM $table WHERE isSynced = 0'),
      );
      if ((count ?? 0) > 0) return true;
    }
    return false;
  }

  /// Wipes all user data. Device preferences (theme) are kept so logging
  /// out doesn't reset the look of the app; the start-screen business is
  /// cleared because it belongs to the signed-out account.
  static Future<void> deleteAllCacheData() async {
    final db = await getDatabase();
    final tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%';",
    );
    for (var table in tables) {
      final tableName = table['name'].toString();
      if (tableName == SettingsTable.tableName) continue;
      await db.delete(tableName);
    }
    await db.update(SettingsTable.tableName, {'defaultBusinessId': null});
  }
}
