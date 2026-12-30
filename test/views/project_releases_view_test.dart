import 'package:digital_munshi/models/project_model.dart';
import 'package:digital_munshi/models/project_releases.dart';
import 'package:digital_munshi/models/project_stage.dart';
import 'package:digital_munshi/providers/project_provider/project_provider.dart';
import 'package:digital_munshi/views/projects_views/project_detail_view.dart';
import 'package:digital_munshi/views/projects_views/project_form_view.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Projects extends ProjectNotifier {
  _Projects(this.first);
  final ProjectModel first;

  @override
  Future<List<ProjectModel>> build() async => [first];
  @override
  Future<void> saveProject(ProjectModel project) async =>
      state = AsyncData([project]);
}

final _phone = TargetPlatformVariant.only(TargetPlatform.android);
final _computer = TargetPlatformVariant.only(TargetPlatform.windows);

// Run the website's test with: flutter test --platform chrome <this file>

ProjectModel _project(int? day) => ProjectModel(
  id: 'p1',
  appName: 'App',
  owner: 'Bilal',
  email: 'c@mail.com',
  password: '',
  keystorePassword: '',
  backupCodes: const [],
  createdAt: DateTime(2026),
  endDate: DateTime(2026),
  paymentStatus: PaymentStatus.unpaid,
).withTestingDay(day);

void main() {
  late ProviderContainer container;
  ProjectModel saved() => container.read(projectProvider).value!.single;

  Future<void> open(
    WidgetTester tester,
    ProjectModel project, {
    Widget? page,
    double width = 400,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 2400);
    addTearDown(tester.view.reset);
    container = ProviderContainer(
      overrides: [projectProvider.overrideWith(() => _Projects(project))],
    );
    addTearDown(container.dispose);
    await container.read(projectProvider.future);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: page ?? ProjectDetailView(project: project)),
      ),
    );
    await tester.pumpAndSettle();
  }

  // Toasts close themselves with a timer.
  Future<void> finish(WidgetTester tester) =>
      tester.pump(const Duration(seconds: 10));

  testWidgets('phone: shows the plan and records the 1st release', (t) async {
    await open(t, _project(3));
    expect(find.text('0 of 3 used'), findsOneWidget);
    expect(find.textContaining('Planned for day 7'), findsOneWidget);
    expect(find.textContaining('Planned for day 12'), findsOneWidget);

    await t.tap(find.text('1st release'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, '1.0.0');
    await t.tap(find.text('SAVE'));
    await t.pumpAndSettle();

    expect(find.text('1 of 3 used'), findsOneWidget);
    expect(find.textContaining('Done, day 1'), findsOneWidget);
    expect(saved().releases.done.single.versionName, '1.0.0');
    await finish(t);
  }, variant: _phone);

  testWidgets('phone: undoes the latest release', (t) async {
    final p = _project(3);
    await open(
      t,
      p.copyWith(
        releases: p.releases.record(
          TestingRelease(number: 1, date: p.testingStart!),
          DateTime.now(),
        ),
      ),
    );
    await t.tap(find.text('1st release'));
    await t.pumpAndSettle();
    await t.tap(find.text('Not uploaded yet'));
    await t.pumpAndSettle();
    expect(saved().releases.used, 0);
    await finish(t);
  }, variant: _phone);

  testWidgets('phone: from day 11 it asks for the 2nd release', (t) async {
    await open(t, _project(null));
    await t.tap(find.text(ProjectStage.closedTesting.label).first);
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '11');
    await t.tap(find.text('SAVE'));
    await t.pumpAndSettle();
    expect(find.text('When will you upload the 2nd release?'), findsOneWidget);
    expect(saved().secondReleaseDay, isNull);

    await t.tap(find.textContaining('Day 12 ·'));
    await t.pumpAndSettle();
    expect(saved().secondReleaseDay, 12);
    await finish(t);
  }, variant: _phone);

  testWidgets('not in the Windows version', (t) async {
    await open(t, _project(3));
    expect(find.text('CLIENT ACCOUNT'), findsOneWidget);
    expect(find.text('RELEASES'), findsNothing);
    expect(find.text('2nd release'), findsNothing);
  }, variant: _computer, skip: kIsWeb);

  testWidgets('website on a computer: plan, record and ask', (t) async {
    await open(t, _project(3), width: 700);
    expect(find.text('0 of 3 used'), findsOneWidget);
    await t.tap(find.text('1st release'));
    await t.pumpAndSettle();
    await t.tap(find.text('SAVE'));
    await t.pumpAndSettle();
    expect(saved().releases.used, 1);
    await finish(t);

    await open(t, _project(null), width: 700);
    await t.tap(find.text(ProjectStage.closedTesting.label).first);
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '11');
    await t.tap(find.text('SAVE'));
    await t.pumpAndSettle();
    expect(find.text('When will you upload the 2nd release?'), findsOneWidget);
  }, variant: _computer, skip: !kIsWeb);

  testWidgets('computer: no question about releases from day 11', (t) async {
    await open(t, _project(null));
    await t.tap(find.text(ProjectStage.closedTesting.label).first);
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '11');
    await t.tap(find.text('SAVE'));
    await t.pumpAndSettle();
    expect(saved().testingDay(), 11);
    expect(find.byType(SimpleDialog), findsNothing);
  }, variant: _computer, skip: kIsWeb);

  testWidgets('a release recorded while the form is open is kept', (t) async {
    final p = _project(3);
    await open(t, p, page: ProjectFormView(project: p), width: 700);
    await container
        .read(projectProvider.notifier)
        .recordRelease(
          'p1',
          TestingRelease(number: 1, date: p.testingStart!),
        );
    await t.enterText(find.byType(TextField).first, 'New name');
    await t.tap(find.text('UPDATE PROJECT'));
    await t.pumpAndSettle();
    expect(saved().appName, 'New name');
    expect(saved().releases.used, 1);
    await finish(t);
  }, variant: TargetPlatformVariant({..._phone.values, ..._computer.values}));
}
