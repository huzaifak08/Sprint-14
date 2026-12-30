import 'package:digital_munshi/cache/init_cache.dart';
import 'package:digital_munshi/cache/tables/project_table.dart';
import 'package:digital_munshi/models/project_releases.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The projects table as version 26 created it.
const _v26 = '''
  CREATE TABLE projects (
    id TEXT PRIMARY KEY, appName TEXT NOT NULL, owner TEXT NOT NULL,
    packageName TEXT NOT NULL DEFAULT '', amountPkr INTEGER,
    email TEXT NOT NULL, password TEXT NOT NULL,
    keystorePassword TEXT NOT NULL, backupCodes TEXT NOT NULL,
    createdAt TEXT NOT NULL, endDate TEXT NOT NULL,
    paymentStatus TEXT NOT NULL, stageDates TEXT NOT NULL DEFAULT '{}',
    testingDayAtUpdate INTEGER, testingUpdateDate TEXT, updatedAt TEXT,
    isSynced INTEGER NOT NULL, lastSyncAttempt TEXT,
    isDeleted INTEGER NOT NULL)''';

const _row = <String, Object?>{
  'id': 'p1',
  'appName': 'App',
  'owner': 'Bilal',
  'packageName': 'com.a.b',
  'amountPkr': 100,
  'email': 'c@mail.com',
  'password': 'x',
  'keystorePassword': 'y',
  'backupCodes': '["1"]',
  'createdAt': '2026-12-01T00:00:00.000',
  'endDate': '2026-12-01T00:00:00.000',
  'paymentStatus': 'unpaid',
  'stageDates': '{"closedTesting":"2026-12-28T00:00:00.000"}',
  'testingDayAtUpdate': 3,
  'testingUpdateDate': '2026-12-30T09:00:00.000',
  'updatedAt': '2026-12-30T09:00:00.000',
  'isSynced': 0, // an edit still waiting to be uploaded
  'lastSyncAttempt': null,
  'isDeleted': 0,
};

void main() {
  setUpAll(sqfliteFfiInit);

  test('version 26 projects open unchanged, also when run twice', () async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    addTearDown(() async {
      await db.close();
      LocalCacheManager.database = null;
    });
    await db.execute(_v26);
    await db.insert('projects', _row);

    await ProjectTable.migrateV27(db);
    await ProjectTable.migrateV27(db);
    LocalCacheManager.database = db;

    final row = (await db.query('projects')).single;
    expect(row, {..._row, 'releases': '{}'});

    final project = (await ProjectTable.getUnsynced()).single;
    expect(project.releases.used, 0);
    expect(project.secondReleaseDay, 7);
    // Written back the same, so its upload can mark it synced.
    expect(
      await LocalCacheManager.markSyncedIfUnchanged(
        ProjectTable.tableName,
        project.toJsonDb(),
      ),
      isTrue,
    );

    await ProjectTable.save(
      project.copyWith(
        releases: project.releases.record(
          TestingRelease(number: 1, date: DateTime(2026, 12, 28)),
          DateTime(2026, 12, 30),
        ),
      ),
    );
    expect((await ProjectTable.getProjects()).single.releases.used, 1);
  });
}
