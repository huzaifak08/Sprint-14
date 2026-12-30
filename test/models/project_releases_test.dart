import 'dart:convert';
import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:digital_munshi/models/project_model.dart';
import 'package:digital_munshi/models/project_releases.dart';
import 'package:digital_munshi/models/project_stage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

String _iso(DateTime d) => DateFormat('yyyy-MM-dd').format(d);
DateTime? _date(Object? s) => s == null ? null : DateTime.parse(s as String);

void main() {
  final cases =
      jsonDecode(File('test/shared/release_cases.json').readAsStringSync())
          as Map<String, dynamic>;

  test('the 2nd release is halfway to day 12; from day 11 nobody guesses', () {
    for (final c in cases['plans'] as List) {
      expect(planSecondRelease(c['day'] as int), c['second'], reason: '$c');
    }
  });

  for (final c in cases['stored'] as List) {
    test('planned day: ${c['name']}', () {
      final p = c['project'] as Map<String, dynamic>;
      Timestamp? at(String key) =>
          p[key] == null ? null : Timestamp.fromDate(_date(p[key])!);
      final project = ProjectModel.fromMap({
        'stageDates': {'closedTesting': at('start')},
        'testingDayAtUpdate': p['reportedDay'],
        'testingUpdateDate': at('reportedOn'),
        'releases': {
          'secondDay': p['secondDay'],
          'secondDayFor': at('secondDayFor'),
        },
      });
      expect(project.secondReleaseDay, c['second']);
    });
  }

  for (final flow in cases['flows'] as List) {
    test(flow['name'], () {
      var project = ProjectModel.fromMap({'id': 'p'});
      for (final step in flow['steps'] as List) {
        final s = step as Map<String, dynamic>;
        final now = _date(s['today'])!.add(const Duration(hours: 15));
        String? error;
        try {
          if (s.containsKey('testingDay')) {
            project = project.withTestingDay(s['testingDay'], now: now);
          } else if (s.containsKey('choose')) {
            project = project.withSecondReleaseDay(s['choose'], now: now);
          } else {
            project = project.copyWith(
              releases: project.releases.record(
                TestingRelease(number: s['record'], date: _date(s['date'])!),
                now,
              ),
            );
          }
        } on ReleaseError catch (e) {
          error = e.name;
        }
        expect(error, s['error'], reason: '$s');
        if (s.containsKey('second')) {
          expect(project.secondReleaseDay, s['second'], reason: '$s');
        }
        if (s.containsKey('start')) {
          final start = project.testingStart;
          expect(start == null ? null : _iso(start), s['start'], reason: '$s');
        }
        if (s.containsKey('done')) {
          expect([
            for (final r in project.releases.done)
              '${r.number}:${_iso(r.date)}',
          ], s['done'], reason: '$s');
        }
        // Whatever happened, both stores give it back unchanged.
        expect(
          ProjectModel.fromJsonDb(project.toJsonDb()).toJsonDb(),
          project.toJsonDb(),
        );
        expect(ProjectModel.fromMap(project.toMap()).toMap(), project.toMap());
      }
    });
  }

  group('correcting and undoing', () {
    final now = DateTime(2026, 12, 30, 12);
    final two = const ProjectReleases()
        .record(TestingRelease(number: 1, date: DateTime(2026, 12, 20)), now)
        .record(TestingRelease(number: 2, date: DateTime(2026, 12, 25)), now);

    test('a correction stays between its neighbours', () {
      final fixed = two.correct(
        TestingRelease(
          number: 1,
          date: DateTime(2026, 12, 21),
          versionName: '1.0.0',
          versionCode: 4,
        ),
        now,
      );
      expect(fixed.done.first.version, '1.0.0 (4)');
      expect(
        () => two.correct(
          TestingRelease(number: 1, date: DateTime(2026, 12, 26)),
          now,
        ),
        throwsA(ReleaseError.afterNext),
      );
    });

    test('only the latest is undone', () {
      expect(two.undoLast(now).done.map((r) => r.number), [1]);
      expect(const ProjectReleases().undoLast(now).updatedAt, isNull);
    });
  });

  test('a project without releases is stored as before', () {
    final p = ProjectModel.fromMap({'id': 'x'});
    expect(p.toMap().containsKey('releases'), isFalse);
    expect(p.toJsonDb()['releases'], '{}');
  });

  test('damaged data counts as not recorded', () {
    final row = ProjectModel.fromMap({'id': 'x'}).toJsonDb();
    for (final bad in ['nope', '[]', '{"done":[{"number":2}]}']) {
      final p = ProjectModel.fromJsonDb({...row, 'releases': bad});
      expect(p.releases.done, isEmpty);
    }
  });

  test('removing the test keeps recorded releases, not the plan', () {
    final now = DateTime(2026, 12, 30);
    final p = ProjectModel.fromMap({}).withTestingDay(3, now: now);
    final done = p.copyWith(
      releases: p.releases.record(
        TestingRelease(number: 1, date: p.testingStart!),
        now,
      ),
    );
    final removed = done.withTestingDay(null, now: now);
    expect(removed.reached(ProjectStage.closedTesting), isFalse);
    expect(removed.releases.used, 1);
    expect(removed.releases.secondDay, isNull);
  });
}
