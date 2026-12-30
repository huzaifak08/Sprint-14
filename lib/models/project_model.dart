import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:digital_munshi/models/project_releases.dart';
import 'package:digital_munshi/models/project_stage.dart';

enum PaymentStatus {
  paid,
  unpaid;

  static PaymentStatus parse(Object? value) =>
      value == 'paid' ? PaymentStatus.paid : PaymentStatus.unpaid;
}

/// A client app project, stored at `users/{uid}/projects/{id}` and cached
/// locally in SQLite (see ProjectTable).
class ProjectModel {
  final String id;
  final String appName;
  final String owner;

  /// The app's Play package name (e.g. com.example.app), '' when not set.
  /// Google's production-access email names it, so it matches exactly.
  final String packageName;

  /// The agreed price in PKR, null when not set.
  final int? amountPkr;

  // Client account used for the project.
  final String email;
  final String password;
  final String keystorePassword;
  final List<String> backupCodes;

  /// The project's start, also the date of [ProjectStage.accountCreated].
  final DateTime createdAt;

  /// The day IARC's email came ([ProjectStage.iarcReceived]); older
  /// projects keep the end date entered by hand.
  final DateTime endDate;
  final PaymentStatus paymentStatus;

  /// When each stage after [ProjectStage.accountCreated] was reached.
  /// [ProjectStage.closedTesting]'s date is the first day of the test.
  final Map<ProjectStage, DateTime> stageDates;

  /// Testing day as last reported, and when it was reported.
  final int? testingDayAtUpdate;
  final DateTime? testingUpdateDate;

  /// Closed testing releases and the plan for the next ones.
  final ProjectReleases releases;

  /// Last local edit time, used to keep the newest edit when two devices
  /// change the same project.
  final DateTime? updatedAt;

  // 🔁 Sync & Cache fields (local only)
  final bool isSynced;
  final DateTime? lastSyncAttempt;
  final bool isDeleted;

  const ProjectModel({
    required this.id,
    required this.appName,
    required this.owner,
    this.packageName = '',
    this.amountPkr,
    required this.email,
    required this.password,
    required this.keystorePassword,
    required this.backupCodes,
    required this.createdAt,
    required this.endDate,
    required this.paymentStatus,
    this.stageDates = const {},
    this.testingDayAtUpdate,
    this.testingUpdateDate,
    this.releases = const ProjectReleases(),
    this.updatedAt,
    this.isSynced = false,
    this.lastSyncAttempt,
    this.isDeleted = false,
  });

  bool get isPaid => paymentStatus == PaymentStatus.paid;

  // ===================== STAGES =====================

  /// When [stage] was reached, or null when it hasn't been.
  DateTime? dateOf(ProjectStage stage) => stage == ProjectStage.accountCreated
      ? createdAt
      : stageDates[stage];

  bool reached(ProjectStage stage) => dateOf(stage) != null;

  /// The furthest stage reached.
  ProjectStage get currentStage => ProjectStage.values.lastWhere(reached);

  /// When IARC's email came: the project is finished then.
  DateTime? get finishedAt => stageDates[ProjectStage.iarcReceived];

  /// Still running: IARC's email hasn't come yet.
  bool get isActive => finishedAt == null;

  /// Whole days spent in the current stage so far (0 on the day reached).
  int daysInStage({DateTime? now}) =>
      daysBetween(dateOf(currentStage)!, now ?? DateTime.now());

  /// First day of the closed test, when known.
  DateTime? get testingStart => stageDates[ProjectStage.closedTesting];

  /// Day 14 of the closed test (the day to apply for production).
  DateTime? get testingLastDay => testingStart == null
      ? null
      : dateOnly(testingStart!).add(const Duration(days: closedTestingDays - 1));

  /// Today's day of the closed test (day 1 is its start), or null when the
  /// test hasn't been started.
  int? testingDay({DateTime? now}) => testingStart == null
      ? null
      : daysBetween(testingStart!, now ?? DateTime.now()) + 1;

  /// The day of the closed test [date] was, or null without a test.
  int? testingDayOn(DateTime date) =>
      testingStart == null ? null : daysBetween(testingStart!, date) + 1;

  /// The calendar date of testing day [day].
  DateTime? dateOfTestingDay(int day) => testingStart == null
      ? null
      : dateOnly(testingStart!).add(Duration(days: day - 1));

  /// The testing day planned for the 2nd release, or null when there is no
  /// test or the owner has to choose. A plan made for another start doesn't
  /// count. Without a saved one (projects from before releases, or a day
  /// entered on the website) it follows from the testing day last reported.
  int? get secondReleaseDay {
    final start = testingStart;
    if (start == null) return null;
    final plannedFor = releases.secondDayFor;
    if (releases.secondDay != null &&
        plannedFor != null &&
        daysBetween(plannedFor, start) == 0) {
      return releases.secondDay;
    }
    final day = testingDayAtUpdate;
    final reported = testingUpdateDate;
    if (day == null || reported == null || testingDayOn(reported) != day) {
      return null;
    }
    return planSecondRelease(day);
  }

  /// The testing day release [number] is planned for (2 and 3 only).
  int? plannedReleaseDay(int number) => switch (number) {
    2 => secondReleaseDay,
    maxTestingReleases when testingStart != null => thirdReleaseDay,
    _ => null,
  };

  /// Days since the release to production while IARC's email is still
  /// awaited, or null when not in that state.
  int? daysWaitingForIarc({DateTime? now}) {
    final released = stageDates[ProjectStage.released];
    if (released == null || finishedAt != null) return null;
    return daysBetween(released, now ?? DateTime.now());
  }

  /// Whether its status needs attention: the last two testing days (or
  /// later), or IARC late.
  bool needsAttention({DateTime? now}) {
    final day = currentStage == ProjectStage.closedTesting
        ? testingDay(now: now)
        : null;
    if (day != null && day >= closedTestingDays - 1) return true;
    final waiting = daysWaitingForIarc(now: now);
    return waiting != null && waiting >= iarcExpectedWithinDays;
  }

  /// A copy with [stage] reached on [date], or not reached when [date] is
  /// null. IARC's date is also the end date.
  ProjectModel withStageDate(ProjectStage stage, DateTime? date) {
    if (stage == ProjectStage.accountCreated) {
      return date == null ? this : copyWith(createdAt: date);
    }
    final dates = {...stageDates};
    if (date == null) {
      dates.remove(stage);
    } else {
      dates[stage] = date;
    }
    return copyWith(
      stageDates: dates,
      endDate: stage == ProjectStage.iarcReceived ? date : null,
      clearTesting: stage == ProjectStage.closedTesting && date == null,
    );
  }

  /// A copy where [now] is day [day] of the closed test: the test started
  /// [day] - 1 days before today. Null [day] removes the test.
  ProjectModel withTestingDay(int? day, {DateTime? now}) {
    final at = now ?? DateTime.now();
    if (day == null || day < 1) {
      final removed = withStageDate(ProjectStage.closedTesting, null);
      return releases.secondDay == null
          ? removed
          : removed.copyWith(releases: releases.withPlan(null, null, at));
    }
    final start = dateOnly(at).subtract(Duration(days: day - 1));
    return withStageDate(ProjectStage.closedTesting, start).copyWith(
      testingDayAtUpdate: day,
      testingUpdateDate: at,
      releases: _releasesFor(start, day, at),
    );
  }

  /// [releases] once the test starts on [start], today being day [day]. The
  /// plan is made when the start is first set or corrected, and is kept once
  /// the 2nd release is recorded. A 1st release recorded on the old start
  /// moves with it.
  ProjectReleases _releasesFor(DateTime start, int day, DateTime now) {
    final old = testingStart;
    final sameStart = old != null && daysBetween(old, start) == 0;
    final keepsPlan = sameStart || releases.isDone(2);
    final plan = (keepsPlan ? secondReleaseDay : null) ??
        (releases.isDone(2) ? null : planSecondRelease(day));
    final planned = releases.withPlan(plan, start, now);

    final first = releases.done.firstOrNull;
    if (old == null ||
        sameStart ||
        first == null ||
        daysBetween(old, first.date) != 0 ||
        (releases.isDone(2) && start.isAfter(releases.done[1].date))) {
      return planned;
    }
    return planned.withDone([
      first.movedTo(start),
      ...releases.done.skip(1),
    ], now);
  }

  /// A copy with the 2nd release planned for testing day [day], chosen by the
  /// owner.
  ProjectModel withSecondReleaseDay(int day, {DateTime? now}) => copyWith(
    releases: releases.withPlan(day, testingStart, now ?? DateTime.now()),
  );

  /// [d] at midnight (local).
  static DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  /// Calendar days from [from] to [to] (negative when [to] is earlier).
  static int daysBetween(DateTime from, DateTime to) => DateTime.utc(
    to.year,
    to.month,
    to.day,
  ).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

  // ===================== copyWith =====================
  /// Pass [clearTesting] to remove both testing fields, [clearAmount] to
  /// remove the amount.
  ProjectModel copyWith({
    String? appName,
    String? owner,
    String? packageName,
    int? amountPkr,
    bool clearAmount = false,
    String? email,
    String? password,
    String? keystorePassword,
    List<String>? backupCodes,
    DateTime? createdAt,
    DateTime? endDate,
    PaymentStatus? paymentStatus,
    Map<ProjectStage, DateTime>? stageDates,
    int? testingDayAtUpdate,
    DateTime? testingUpdateDate,
    bool clearTesting = false,
    ProjectReleases? releases,
    DateTime? updatedAt,
    bool? isSynced,
    DateTime? lastSyncAttempt,
    bool? isDeleted,
  }) {
    return ProjectModel(
      id: id,
      appName: appName ?? this.appName,
      owner: owner ?? this.owner,
      packageName: packageName ?? this.packageName,
      amountPkr: clearAmount ? null : (amountPkr ?? this.amountPkr),
      email: email ?? this.email,
      password: password ?? this.password,
      keystorePassword: keystorePassword ?? this.keystorePassword,
      backupCodes: backupCodes ?? this.backupCodes,
      createdAt: createdAt ?? this.createdAt,
      endDate: endDate ?? this.endDate,
      paymentStatus: paymentStatus ?? this.paymentStatus,
      stageDates: stageDates ?? this.stageDates,
      testingDayAtUpdate: clearTesting
          ? null
          : (testingDayAtUpdate ?? this.testingDayAtUpdate),
      testingUpdateDate: clearTesting
          ? null
          : (testingUpdateDate ?? this.testingUpdateDate),
      releases: releases ?? this.releases,
      updatedAt: updatedAt ?? this.updatedAt,
      isSynced: isSynced ?? this.isSynced,
      lastSyncAttempt: lastSyncAttempt ?? this.lastSyncAttempt,
      isDeleted: isDeleted ?? this.isDeleted,
    );
  }

  // ===================== FIRESTORE =====================
  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'appName': appName,
      'owner': owner,
      'packageName': packageName,
      'amountPkr': amountPkr,
      'email': email,
      'password': password,
      'keystorePassword': keystorePassword,
      'backupCodes': backupCodes,
      'createdAt': Timestamp.fromDate(createdAt),
      'endDate': Timestamp.fromDate(endDate),
      'paymentStatus': paymentStatus.name,
      // For the server's queries; always the furthest stage reached.
      'stage': currentStage.id,
      // Every stage is written, unset ones as null: the save merges, and a
      // missing key would leave a removed date behind in the cloud.
      'stageDates': {
        for (final s in _datedStages) s.id: _timestamp(stageDates[s]),
      },
      'testingDayAtUpdate': testingDayAtUpdate,
      'testingUpdateDate': _timestamp(testingUpdateDate),
      // Left out until used, so saving never clears what this device
      // hasn't heard of yet.
      if (releases.updatedAt != null) 'releases': releases.toMap(),
      'updatedAt': _timestamp(updatedAt),
    };
  }

  /// Cloud copies are synced by definition.
  factory ProjectModel.fromMap(Map<String, dynamic> map) {
    final createdAt = _date(map['createdAt']) ?? DateTime.now();
    return ProjectModel(
      id: map['id'] ?? '',
      appName: map['appName'] ?? '',
      owner: map['owner'] ?? '',
      packageName: map['packageName'] ?? '',
      amountPkr: (map['amountPkr'] as num?)?.toInt(),
      email: map['email'] ?? '',
      password: map['password'] ?? '',
      keystorePassword: map['keystorePassword'] ?? '',
      backupCodes: [
        for (final code in (map['backupCodes'] as List?) ?? const [])
          code.toString(),
      ],
      createdAt: createdAt,
      endDate: _date(map['endDate']) ?? createdAt,
      paymentStatus: PaymentStatus.parse(map['paymentStatus']),
      stageDates: _withLegacyTesting(
        _parseStageDates(map['stageDates']),
        (map['testingDayAtUpdate'] as num?)?.toInt(),
        _date(map['testingUpdateDate']),
      ),
      testingDayAtUpdate: (map['testingDayAtUpdate'] as num?)?.toInt(),
      testingUpdateDate: _date(map['testingUpdateDate']),
      releases: ProjectReleases.parse(map['releases']),
      updatedAt: _date(map['updatedAt']),
      isSynced: true,
    );
  }

  // ===================== LOCAL DB (SQLite) =====================
  Map<String, Object?> toJsonDb() {
    return {
      'id': id,
      'appName': appName,
      'owner': owner,
      'packageName': packageName,
      'amountPkr': amountPkr,
      'email': email,
      'password': password,
      'keystorePassword': keystorePassword,
      'backupCodes': jsonEncode(backupCodes),
      'createdAt': createdAt.toIso8601String(),
      'endDate': endDate.toIso8601String(),
      'paymentStatus': paymentStatus.name,
      // Stage order, so the same dates always encode the same way (the
      // sync compares rows as text).
      'stageDates': jsonEncode({
        for (final s in _datedStages)
          if (stageDates[s] case final d?) s.id: d.toIso8601String(),
      }),
      'testingDayAtUpdate': testingDayAtUpdate,
      'testingUpdateDate': testingUpdateDate?.toIso8601String(),
      'releases': jsonEncode(releases.toJson()),
      'updatedAt': updatedAt?.toIso8601String(),
      'isSynced': isSynced ? 1 : 0,
      'lastSyncAttempt': lastSyncAttempt?.toIso8601String(),
      'isDeleted': isDeleted ? 1 : 0,
    };
  }

  factory ProjectModel.fromJsonDb(Map<String, Object?> json) {
    final createdAt = _date(json['createdAt']) ?? DateTime.now();
    final testingDay = (json['testingDayAtUpdate'] as num?)?.toInt();
    final testingDate = _date(json['testingUpdateDate']);
    return ProjectModel(
      id: json['id'] as String,
      appName: json['appName'] as String? ?? '',
      owner: json['owner'] as String? ?? '',
      packageName: json['packageName'] as String? ?? '',
      amountPkr: (json['amountPkr'] as num?)?.toInt(),
      email: json['email'] as String? ?? '',
      password: json['password'] as String? ?? '',
      keystorePassword: json['keystorePassword'] as String? ?? '',
      backupCodes: _decodeCodes(json['backupCodes']),
      createdAt: createdAt,
      endDate: _date(json['endDate']) ?? createdAt,
      paymentStatus: PaymentStatus.parse(json['paymentStatus']),
      stageDates: _withLegacyTesting(
        _decodeStageDates(json['stageDates']),
        testingDay,
        testingDate,
      ),
      testingDayAtUpdate: testingDay,
      testingUpdateDate: testingDate,
      releases: _decodeReleases(json['releases']),
      updatedAt: _date(json['updatedAt']),
      isSynced: json['isSynced'] == 1,
      lastSyncAttempt: _date(json['lastSyncAttempt']),
      isDeleted: json['isDeleted'] == 1,
    );
  }

  // ===================== HELPERS =====================
  /// Stages with a stored date (the first one is [createdAt]).
  static final _datedStages = ProjectStage.values.skip(1).toList();

  static DateTime? _date(Object? value) => switch (value) {
    Timestamp t => t.toDate(),
    String s => DateTime.tryParse(s),
    _ => null,
  };

  static Timestamp? _timestamp(DateTime? d) =>
      d == null ? null : Timestamp.fromDate(d);

  static Map<ProjectStage, DateTime> _parseStageDates(Object? value) {
    if (value is! Map) return const {};
    return {
      for (final s in _datedStages) s: ?_date(value[s.id]),
    };
  }

  static Map<ProjectStage, DateTime> _decodeStageDates(Object? value) {
    if (value is! String || value.isEmpty) return const {};
    try {
      return _parseStageDates(jsonDecode(value));
    } on FormatException {
      return const {};
    }
  }

  static ProjectReleases _decodeReleases(Object? value) {
    if (value is! String || value.isEmpty) return const ProjectReleases();
    try {
      return ProjectReleases.parse(jsonDecode(value));
    } on FormatException {
      return const ProjectReleases();
    }
  }

  /// Projects saved before stages were tracked only have the testing day:
  /// their closed test started [day] - 1 days before it was reported.
  static Map<ProjectStage, DateTime> _withLegacyTesting(
    Map<ProjectStage, DateTime> dates,
    int? day,
    DateTime? reportedAt,
  ) {
    if (dates.containsKey(ProjectStage.closedTesting) ||
        day == null ||
        day < 1 ||
        reportedAt == null) {
      return dates;
    }
    return {
      ...dates,
      ProjectStage.closedTesting: dateOnly(
        reportedAt,
      ).subtract(Duration(days: day - 1)),
    };
  }

  static List<String> _decodeCodes(Object? value) {
    if (value is! String || value.isEmpty) return const [];
    try {
      return [for (final c in jsonDecode(value) as List) c.toString()];
    } on FormatException {
      return const [];
    }
  }
}
