/// The steps a client app goes through on its way to Google Play, in order.
///
/// The ids are stored in Firestore (`stage`, `stageDates`) and used by the
/// server (functions/src/projects.js): never rename them, and keep the
/// order in step with `STAGES` there.
enum ProjectStage {
  /// The project's start date ([ProjectModel.createdAt]); always reached.
  accountCreated('Account created'),
  appSubmitted('App submitted'),

  /// Its date is the first day of the 14-day closed test.
  closedTesting('Closed testing'),
  productionApplied('Production applied'),

  /// Google's "production access granted" email (Claude reports it).
  productionGranted('Production access granted'),
  released('Released to production'),

  /// IARC's rating email (Claude reports it): the project's end date.
  iarcReceived('IARC received');

  final String label;
  const ProjectStage(this.label);

  String get id => name;

  /// The stage stored as [id], or null for one this app version doesn't know.
  static ProjectStage? fromId(Object? id) =>
      values.where((s) => s.name == id).firstOrNull;

  /// The stage after this one, or null for the last.
  ProjectStage? get next => index + 1 < values.length ? values[index + 1] : null;

  bool isAfter(ProjectStage other) => index > other.index;
}

/// Length of Google Play's closed test, in days.
const int closedTestingDays = 14;

/// Days after the release to production within which IARC's email is
/// expected; later, a reminder says it's late.
const int iarcExpectedWithinDays = 7;
