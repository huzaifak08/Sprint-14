import 'package:sqflite/sqflite.dart';
import 'package:digital_munshi/cache/init_cache.dart';
import 'package:digital_munshi/models/savings_entry_model.dart';

/// Planned payments of Savings Planner events.
class SavingsEntryTable {
  static const String tableName = "event_savings_entries";

  static Future<void> createTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableName (
        id TEXT PRIMARY KEY,
        eventId TEXT NOT NULL,
        createdById TEXT NOT NULL,
        title TEXT NOT NULL,
        amount REAL NOT NULL,
        note TEXT,
        dueDate TEXT,
        reminderDaysBefore INTEGER,
        reminderMinuteOfDay INTEGER NOT NULL,
        repeat TEXT NOT NULL,
        isDone INTEGER NOT NULL,
        doneAt TEXT,
        createdAt TEXT NOT NULL,
        updatedAt TEXT,
        isSynced INTEGER NOT NULL,
        isDeleted INTEGER NOT NULL,
        lastSyncAttempt TEXT
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_savings_event ON $tableName (eventId)',
    );
  }

  static Future<void> save(SavingsEntryModel entry) async {
    final db = await LocalCacheManager.getDatabase();
    await db.insert(
      tableName,
      entry.toJsonDb(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Future<void> saveAll(List<SavingsEntryModel> entries) async {
    if (entries.isEmpty) return;
    final db = await LocalCacheManager.getDatabase();
    final batch = db.batch();
    for (final e in entries) {
      batch.insert(
        tableName,
        e.toJsonDb(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  /// Visible entries of one event.
  static Future<List<SavingsEntryModel>> getByEvent(String eventId) async {
    final db = await LocalCacheManager.getDatabase();
    final rows = await db.query(
      tableName,
      where: 'eventId = ? AND isDeleted = 0',
      whereArgs: [eventId],
    );
    return rows.map(SavingsEntryModel.fromJsonDb).toList();
  }

  /// Every row of one event, including unsynced and soft-deleted ones.
  static Future<List<SavingsEntryModel>> getAllRowsByEvent(
    String eventId,
  ) async {
    final rows = await LocalCacheManager.queryAllRows(
      tableName,
      where: 'eventId = ?',
      whereArgs: [eventId],
    );
    return rows.map(SavingsEntryModel.fromJsonDb).toList();
  }

  /// Open entries that have a reminder, across all events (to schedule).
  static Future<List<SavingsEntryModel>> getWithReminders() async {
    final db = await LocalCacheManager.getDatabase();
    final rows = await db.query(
      tableName,
      where:
          'isDeleted = 0 AND isDone = 0 AND dueDate IS NOT NULL '
          'AND reminderDaysBefore IS NOT NULL',
    );
    return rows.map(SavingsEntryModel.fromJsonDb).toList();
  }

  static Future<List<SavingsEntryModel>> getUnsynced() async {
    final db = await LocalCacheManager.getDatabase();
    final rows = await db.query(tableName, where: 'isSynced = 0');
    return rows.map(SavingsEntryModel.fromJsonDb).toList();
  }

  static Future<void> hardDelete(String id) async {
    final db = await LocalCacheManager.getDatabase();
    await db.delete(tableName, where: 'id = ?', whereArgs: [id]);
  }
}
