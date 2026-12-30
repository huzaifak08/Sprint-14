import 'dart:developer' as dev;
import 'package:sqflite/sqflite.dart';
import 'package:digital_munshi/cache/init_cache.dart';
import 'package:digital_munshi/models/project_model.dart';

/// Local cache of the owner's projects (`users/{uid}/projects`).
class ProjectTable {
  static const String tableName = 'projects';

  /// --- CREATE TABLE ---
  /// Called by LocalCacheManager during onCreate or onUpgrade.
  static Future<void> createTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableName (
        id TEXT PRIMARY KEY,
        appName TEXT NOT NULL,
        owner TEXT NOT NULL,
        packageName TEXT NOT NULL DEFAULT '',
        amountPkr INTEGER,
        email TEXT NOT NULL,
        password TEXT NOT NULL,
        keystorePassword TEXT NOT NULL,
        backupCodes TEXT NOT NULL,
        createdAt TEXT NOT NULL,
        endDate TEXT NOT NULL,
        paymentStatus TEXT NOT NULL,
        stageDates TEXT NOT NULL DEFAULT '{}',
        testingDayAtUpdate INTEGER,
        testingUpdateDate TEXT,
        releases TEXT NOT NULL DEFAULT '{}',
        updatedAt TEXT,
        isSynced INTEGER NOT NULL,
        lastSyncAttempt TEXT,
        isDeleted INTEGER NOT NULL
      )
    ''');
    dev.log("Project Table Created", name: "ProjectTable");
  }

  /// v25: drops the old `currentStep` column (project steps are no longer
  /// tracked). SQLite can't reliably drop a NOT NULL column on older Android
  /// versions, so the table is rebuilt and every row (including unsynced
  /// edits) is copied across.
  static Future<void> migrateV25(Database db) async {
    final info = await db.rawQuery('PRAGMA table_info($tableName)');
    if (info.isEmpty || !info.any((c) => c['name'] == 'currentStep')) return;

    const old = '${tableName}_v24';
    const columns =
        'id, appName, owner, email, password, keystorePassword, backupCodes, '
        'createdAt, endDate, paymentStatus, testingDayAtUpdate, '
        'testingUpdateDate, updatedAt, isSynced, lastSyncAttempt, isDeleted';

    await db.execute('DROP TABLE IF EXISTS $old');
    await db.execute('ALTER TABLE $tableName RENAME TO $old');
    await createTable(db);
    await db.execute(
      'INSERT INTO $tableName ($columns) SELECT $columns FROM $old',
    );
    await db.execute('DROP TABLE $old');
  }

  /// v26: package name, amount and stage dates. Each row's stage dates are
  /// filled in from its testing day (as the model reads it), so a row read
  /// and written back stays identical and the sync can mark it synced.
  static Future<void> migrateV26(Database db) async {
    final info = await db.rawQuery('PRAGMA table_info($tableName)');
    if (info.isEmpty) return;
    await LocalCacheManager.addColumnIfMissing(
      db,
      tableName,
      'packageName',
      "TEXT NOT NULL DEFAULT ''",
    );
    await LocalCacheManager.addColumnIfMissing(
      db,
      tableName,
      'amountPkr',
      'INTEGER',
    );
    await LocalCacheManager.addColumnIfMissing(
      db,
      tableName,
      'stageDates',
      "TEXT NOT NULL DEFAULT '{}'",
    );
    for (final row in await db.query(tableName)) {
      final dates = ProjectModel.fromJsonDb(row).toJsonDb()['stageDates'];
      await db.update(
        tableName,
        {'stageDates': dates},
        where: 'id = ?',
        whereArgs: [row['id']],
      );
    }
  }

  /// v27: closed testing releases. `{}` is how the model writes a project
  /// without any, so existing rows need no change.
  static Future<void> migrateV27(Database db) async {
    final info = await db.rawQuery('PRAGMA table_info($tableName)');
    if (info.isEmpty) return;
    await LocalCacheManager.addColumnIfMissing(
      db,
      tableName,
      'releases',
      "TEXT NOT NULL DEFAULT '{}'",
    );
  }

  /// --- VISIBLE PROJECTS (newest first) ---
  static Future<List<ProjectModel>> getProjects() async {
    final db = await LocalCacheManager.getDatabase();
    final rows = await db.query(
      tableName,
      where: 'isDeleted = 0',
      orderBy: 'createdAt DESC',
    );
    return rows.map(ProjectModel.fromJsonDb).toList();
  }

  /// --- EVERY ROW (incl. pending deletes), for the sync merge ---
  static Future<List<ProjectModel>> getAllRows() async {
    final rows = await LocalCacheManager.queryAllRows(tableName);
    return rows.map(ProjectModel.fromJsonDb).toList();
  }

  static Future<List<ProjectModel>> getUnsynced() async {
    final db = await LocalCacheManager.getDatabase();
    final rows = await db.query(tableName, where: 'isSynced = 0');
    return rows.map(ProjectModel.fromJsonDb).toList();
  }

  static Future<bool> hasUnsynced() async {
    final db = await LocalCacheManager.getDatabase();
    final count = Sqflite.firstIntValue(
      await db.rawQuery('SELECT COUNT(*) FROM $tableName WHERE isSynced = 0'),
    );
    return (count ?? 0) > 0;
  }

  /// --- SAVE LOCAL EDIT ---
  static Future<void> save(ProjectModel project) async {
    final db = await LocalCacheManager.getDatabase();
    await db.insert(
      tableName,
      project.toJsonDb(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// --- APPLY CLOUD COPIES ---
  static Future<void> saveFromCloud(List<ProjectModel> projects) =>
      LocalCacheManager.saveFromCloud(tableName, [
        for (final p in projects) p.toJsonDb(),
      ]);

  /// --- HARD DELETE (after the cloud delete succeeded) ---
  static Future<void> hardDelete(String id) async {
    final db = await LocalCacheManager.getDatabase();
    await db.delete(tableName, where: 'id = ?', whereArgs: [id]);
  }
}
