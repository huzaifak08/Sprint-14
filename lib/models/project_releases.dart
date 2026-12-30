import 'package:cloud_firestore/cloud_firestore.dart';

/// Google Play closed testing releases of one project: the first is the main
/// one, the other two are updates.
///
/// The same rules are in functions/src/projects.js and mcp-server; all three
/// are checked against test/shared/release_cases.json.
const int maxTestingReleases = 3;

/// The testing day the last release is always planned for.
const int thirdReleaseDay = 12;

/// The 2nd release's day when today is testing day [day]: halfway to the 3rd.
/// Null from the day before the 3rd: nothing is free in between, so the owner
/// is asked.
int? planSecondRelease(int day) => day < 1 || day >= thirdReleaseDay - 1
    ? null
    : (day + thirdReleaseDay) ~/ 2;

/// "1st", "2nd" or "3rd".
String releaseOrdinal(int number) => const ['1st', '2nd', '3rd'][number - 1];

/// Why a release can't be recorded. [message] is shown as it is.
enum ReleaseError implements Exception {
  number('The release must be 1, 2 or 3.'),
  limit('All 3 closed testing releases are used. A 4th is not allowed.'),
  order('Record the release before this one first.'),
  future("The date can't be in the future."),
  beforePrevious("The date can't be before the previous release."),
  afterNext("The date can't be after the next release.");

  final String message;
  const ReleaseError(this.message);
}

/// One release uploaded to closed testing.
class TestingRelease {
  final int number;
  final DateTime date;

  /// '' and null when not known.
  final String versionName;
  final int? versionCode;

  const TestingRelease({
    required this.number,
    required this.date,
    this.versionName = '',
    this.versionCode,
  });

  TestingRelease movedTo(DateTime date) => TestingRelease(
    number: number,
    date: date,
    versionName: versionName,
    versionCode: versionCode,
  );

  /// "1.2.0 (14)", or '' when not known.
  String get version => [
    if (versionName.isNotEmpty) versionName,
    if (versionCode != null) '($versionCode)',
  ].join(' ');
}

/// A project's releases and the plan for the 2nd. Stored as one field
/// (`releases`) with its own edit time, so an edit of the project's other
/// details made elsewhere never undoes them.
class ProjectReleases {
  /// In order: 1, 2, 3.
  final List<TestingRelease> done;

  /// The testing day planned for the 2nd release, and the first testing day
  /// it was worked out for: it no longer counts once the start is corrected.
  final int? secondDay;
  final DateTime? secondDayFor;

  /// Null when nothing was ever recorded or planned.
  final DateTime? updatedAt;

  const ProjectReleases({
    this.done = const [],
    this.secondDay,
    this.secondDayFor,
    this.updatedAt,
  });

  int get used => done.length;

  /// The release to upload next, or null when all are used.
  int? get next => used < maxTestingReleases ? used + 1 : null;

  bool isDone(int number) => number <= used;

  ProjectReleases withPlan(int? day, DateTime? start, DateTime now) =>
      ProjectReleases(
        done: done,
        secondDay: day,
        secondDayFor: day == null ? null : start,
        updatedAt: now,
      );

  ProjectReleases withDone(List<TestingRelease> done, DateTime now) =>
      ProjectReleases(
        done: done,
        secondDay: secondDay,
        secondDayFor: secondDayFor,
        updatedAt: now,
      );

  /// Adds [release]. One already recorded changes nothing. Throws a
  /// [ReleaseError] when it isn't allowed.
  ProjectReleases record(TestingRelease release, DateTime now) {
    if (release.number > maxTestingReleases) throw ReleaseError.limit;
    if (release.number < 1) throw ReleaseError.number;
    if (isDone(release.number)) return this;
    if (release.number != next) throw ReleaseError.order;
    _checkDate(release, now);
    return withDone([...done, release], now);
  }

  /// Replaces the recorded release with the same number.
  ProjectReleases correct(TestingRelease release, DateTime now) {
    if (release.number < 1 || !isDone(release.number)) throw ReleaseError.order;
    _checkDate(release, now);
    return withDone([
      for (final r in done) r.number == release.number ? release : r,
    ], now);
  }

  /// Removes the latest release (only that one, so the order holds).
  ProjectReleases undoLast(DateTime now) =>
      done.isEmpty ? this : withDone(done.sublist(0, used - 1), now);

  void _checkDate(TestingRelease release, DateTime now) {
    final day = _day(release.date);
    if (day.isAfter(_day(now))) throw ReleaseError.future;
    for (final other in done) {
      final otherDay = _day(other.date);
      if (other.number < release.number && day.isBefore(otherDay)) {
        throw ReleaseError.beforePrevious;
      }
      if (other.number > release.number && day.isAfter(otherDay)) {
        throw ReleaseError.afterNext;
      }
    }
  }

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  // ===================== STORAGE =====================
  /// For Firestore. Every key is written: the save merges, and a missing one
  /// would leave an old plan behind.
  Map<String, dynamic> toMap() => _encode((d) => Timestamp.fromDate(d));

  /// For SQLite, as JSON: `{}` until something is recorded or planned.
  Map<String, dynamic> toJson() =>
      updatedAt == null ? const {} : _encode((d) => d.toIso8601String());

  Map<String, dynamic> _encode(Object Function(DateTime d) date) => {
    'done': [
      for (final r in done)
        {
          'number': r.number,
          'date': date(r.date),
          'versionName': r.versionName,
          'versionCode': r.versionCode,
        },
    ],
    'secondDay': secondDay,
    'secondDayFor': secondDayFor == null ? null : date(secondDayFor!),
    'updatedAt': updatedAt == null ? null : date(updatedAt!),
  };

  /// Reads either form. Anything unreadable counts as not recorded.
  factory ProjectReleases.parse(Object? value) {
    if (value is! Map) return const ProjectReleases();
    final list = value['done'];
    final done = <TestingRelease>[];
    for (final r in list is List ? list : const []) {
      final date = r is Map ? _date(r['date']) : null;
      if (date == null || r['number'] != done.length + 1) break;
      if (done.length == maxTestingReleases) break;
      done.add(
        TestingRelease(
          number: done.length + 1,
          date: date,
          versionName: '${r['versionName'] ?? ''}',
          versionCode: (r['versionCode'] as num?)?.toInt(),
        ),
      );
    }
    return ProjectReleases(
      done: done,
      secondDay: (value['secondDay'] as num?)?.toInt(),
      secondDayFor: _date(value['secondDayFor']),
      updatedAt: _date(value['updatedAt']),
    );
  }

  static DateTime? _date(Object? value) => switch (value) {
    Timestamp t => t.toDate(),
    String s => DateTime.tryParse(s),
    _ => null,
  };
}
