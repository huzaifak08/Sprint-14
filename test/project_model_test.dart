import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:digital_munshi/models/project_model.dart';
import 'package:digital_munshi/models/project_stage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ProjectModel', () {
    test('parses a stored document, including null testing fields', () {
      final p = ProjectModel.fromMap({
        'id': 'abc',
        'appName': 'Sample App',
        'owner': 'Alex',
        'email': 'a@b.com',
        'password': 'x',
        'keystorePassword': 'y',
        'backupCodes': ['0042', 1234],
        'createdAt': Timestamp.fromDate(DateTime(2026, 1, 1)),
        'endDate': Timestamp.fromDate(DateTime(2026, 1, 31)),
        'paymentStatus': 'paid',
        'testingDayAtUpdate': null,
        'testingUpdateDate': null,
      });

      expect(p.backupCodes, ['0042', '1234']);
      expect(p.isPaid, isTrue);
      expect(p.testingDayAtUpdate, isNull);
      // Active until IARC's email comes, whatever the old end date says.
      expect(p.isActive, isTrue);
      expect(p.currentStage, ProjectStage.accountCreated);
    });

    test('defaults missing fields safely', () {
      final p = ProjectModel.fromMap({'id': 'x'});
      expect(p.paymentStatus, PaymentStatus.unpaid);
      expect(p.backupCodes, isEmpty);
      expect(p.endDate, p.createdAt);
    });

    test('round-trips through toMap; legacy step field is dropped', () {
      final p = ProjectModel.fromMap({
        'id': 'r',
        'appName': 'App',
        'createdAt': Timestamp.fromDate(DateTime(2026, 3, 1)),
        'endDate': Timestamp.fromDate(DateTime(2026, 3, 31)),
        // Older documents still carry this; it is no longer tracked.
        'currentStep': 4,
        'testingDayAtUpdate': 7,
        'testingUpdateDate': Timestamp.fromDate(DateTime(2026, 3, 10)),
      });
      final again = ProjectModel.fromMap(p.toMap());
      expect(again.toMap(), p.toMap());
      expect(again.paymentStatus, PaymentStatus.unpaid);
      expect(p.toMap().containsKey('currentStep'), isFalse);
      expect(p.toJsonDb().containsKey('currentStep'), isFalse);
    });

    test('cloud copies are synced; SQLite round-trip keeps every field', () {
      final cloud = ProjectModel.fromMap({
        'id': 'db',
        'appName': 'Demo App',
        'owner': 'Sam',
        'email': 'g@x.com',
        'password': 'p',
        'keystorePassword': 'k',
        'backupCodes': ['11112222', '33334444'],
        'createdAt': Timestamp.fromDate(DateTime(2026, 1, 10)),
        'endDate': Timestamp.fromDate(DateTime(2026, 2, 8)),
        'paymentStatus': 'paid',
        'testingDayAtUpdate': 4,
        'testingUpdateDate': Timestamp.fromDate(DateTime(2026, 1, 20)),
        'updatedAt': Timestamp.fromDate(DateTime(2026, 1, 21, 9, 30)),
      });
      expect(cloud.isSynced, isTrue);
      expect(cloud.isDeleted, isFalse);

      final pending = cloud.copyWith(isSynced: false, isDeleted: true);
      final back = ProjectModel.fromJsonDb(pending.toJsonDb());
      expect(back.toJsonDb(), pending.toJsonDb());
      expect(back.backupCodes, ['11112222', '33334444']);
      expect(back.isSynced, isFalse);
      expect(back.isDeleted, isTrue);
      expect(back.updatedAt, DateTime(2026, 1, 21, 9, 30));
    });

    test('corrupt cached backup codes decode to an empty list', () {
      final row = ProjectModel.fromMap({'id': 'c'}).toJsonDb()
        ..['backupCodes'] = 'not json';
      expect(ProjectModel.fromJsonDb(row).backupCodes, isEmpty);
    });

    test('copyWith clearTesting removes both testing fields', () {
      final p = ProjectModel.fromMap({
        'testingDayAtUpdate': 3,
        'testingUpdateDate': Timestamp.now(),
      }).copyWith(clearTesting: true);
      expect(p.testingDayAtUpdate, isNull);
      expect(p.testingUpdateDate, isNull);
    });

    test('current stage is the furthest one with a date', () {
      final p = ProjectModel.fromMap({
        'createdAt': Timestamp.fromDate(DateTime(2026, 1, 1)),
        'stageDates': {
          'appSubmitted': Timestamp.fromDate(DateTime(2026, 1, 3)),
          'productionApplied': Timestamp.fromDate(DateTime(2026, 1, 20)),
          'released': null,
        },
      });
      expect(p.currentStage, ProjectStage.productionApplied);
      expect(p.reached(ProjectStage.closedTesting), isFalse);
      expect(p.daysInStage(now: DateTime(2026, 1, 23, 18)), 3);
    });

    test('testing day N today: test started N-1 days ago, day 14 follows', () {
      final now = DateTime(2026, 12, 26, 15, 30);
      final p = ProjectModel.fromMap({}).withTestingDay(5, now: now);
      expect(p.testingStart, DateTime(2026, 12, 22));
      expect(p.testingLastDay, DateTime(2027, 1, 4));
      expect(p.testingDay(now: now), 5);
      expect(p.testingDay(now: DateTime(2027, 1, 4, 9)), 14);
      expect(p.testingDayAtUpdate, 5);
      expect(p.testingUpdateDate, now);
      expect(p.currentStage, ProjectStage.closedTesting);
      expect(p.needsAttention(now: DateTime(2027, 1, 2)), isFalse);
      expect(p.needsAttention(now: DateTime(2027, 1, 3)), isTrue); // day 13

      final removed = p.withTestingDay(null);
      expect(removed.testingStart, isNull);
      expect(removed.testingDayAtUpdate, isNull);
    });

    test('older projects get their test start from the testing day', () {
      final p = ProjectModel.fromMap({
        'testingDayAtUpdate': 4,
        'testingUpdateDate': Timestamp.fromDate(DateTime(2026, 3, 10, 20)),
      });
      expect(p.testingStart, DateTime(2026, 3, 7));
      final cached = ProjectModel.fromJsonDb(
        ProjectModel.fromMap({
          'id': 'old',
          'testingDayAtUpdate': 4,
          'testingUpdateDate': Timestamp.fromDate(DateTime(2026, 3, 10)),
        }).toJsonDb()..['stageDates'] = '{}',
      );
      expect(cached.testingStart, DateTime(2026, 3, 7));
    });

    test('IARC finishes the project and becomes the end date', () {
      final released = ProjectModel.fromMap({}).withStageDate(
        ProjectStage.released,
        DateTime(2026, 5, 1),
      );
      expect(released.daysWaitingForIarc(now: DateTime(2026, 5, 7)), 6);
      expect(released.needsAttention(now: DateTime(2026, 5, 7)), isFalse);
      expect(released.needsAttention(now: DateTime(2026, 5, 8)), isTrue);

      final done = released.withStageDate(
        ProjectStage.iarcReceived,
        DateTime(2026, 5, 4),
      );
      expect(done.isActive, isFalse);
      expect(done.endDate, DateTime(2026, 5, 4));
      expect(done.daysWaitingForIarc(), isNull);
      expect(done.currentStage, ProjectStage.iarcReceived);
    });

    test('stages, amount and package survive Firestore and SQLite', () {
      final p = ProjectModel.fromMap({'id': 's'})
          .copyWith(amountPkr: 45000, packageName: 'com.tippora.app')
          .withStageDate(ProjectStage.appSubmitted, DateTime(2026, 2, 1))
          .withStageDate(ProjectStage.productionGranted, DateTime(2026, 3, 1));
      final map = p.toMap();
      expect(map['stage'], 'productionGranted');
      // Unset stages are written as null, so a cleared one is cleared in
      // the cloud too (the save merges).
      expect((map['stageDates'] as Map).containsKey('released'), isTrue);
      expect((map['stageDates'] as Map)['released'], isNull);

      final cloud = ProjectModel.fromMap(map);
      expect(cloud.toMap(), map);
      expect(cloud.amountPkr, 45000);

      final db = ProjectModel.fromJsonDb(p.toJsonDb());
      expect(db.toJsonDb(), p.toJsonDb());
      expect(db.stageDates, p.stageDates);
      expect(db.copyWith(clearAmount: true).amountPkr, isNull);
    });
  });
}
