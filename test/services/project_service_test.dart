import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:digital_munshi/models/project_model.dart';
import 'package:digital_munshi/models/project_releases.dart';
import 'package:digital_munshi/services/project_service.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

/// Two devices, one project: releases and the other details never undo each
/// other, whichever is saved last.
void main() {
  late FakeFirebaseFirestore db;
  late ProjectService service;
  late DocumentReference<Map<String, dynamic>> doc;

  final base = ProjectModel.fromMap({
    'id': 'p1',
    'appName': 'App',
    'createdAt': Timestamp.fromDate(DateTime(2026, 12)),
    'updatedAt': Timestamp.fromDate(DateTime(2026, 12, 1)),
  }).withTestingDay(3, now: DateTime(2026, 12, 3));

  DateTime at(int hour) => DateTime(2026, 12, 3, hour);

  ProjectModel released(ProjectModel p, int hour) => p.copyWith(
    updatedAt: at(hour),
    releases: p.releases.record(
      TestingRelease(number: 1, date: DateTime(2026, 12, 1)),
      at(hour),
    ),
  );

  Future<ProjectModel> cloud() async =>
      ProjectModel.fromMap((await doc.get()).data()!);

  setUp(() async {
    db = FakeFirebaseFirestore();
    service = ProjectService(uid: 'u1', firestore: db);
    doc = db.collection('users/u1/projects').doc('p1');
    await doc.set(base.toMap());
  });

  test('a newer edit elsewhere keeps a release recorded on this phone', () async {
    await doc.update({
      'amountPkr': 500,
      'updatedAt': Timestamp.fromDate(at(12)),
    });
    final result = await service.saveProject(released(base, 10));
    expect(result!.amountPkr, 500);
    expect(result.releases.used, 1);
    expect((await cloud()).toMap(), result.toMap());
  });

  test('an edit made before hearing of a release keeps the release', () async {
    await doc.set(released(base, 10).toMap());
    final edited = base.copyWith(amountPkr: 700, updatedAt: at(12));
    final result = await service.saveProject(edited);
    expect(result!.releases.used, 1);
    final saved = await cloud();
    expect(saved.amountPkr, 700);
    expect(saved.releases.used, 1);
    expect(saved.updatedAt, at(12));
  });

  test('a website that knows no releases never removes them', () async {
    await doc.set(released(base, 10).toMap());
    final before = (await doc.get()).data()!['releases'];
    // What the published website writes: every field except this one.
    final old = base.copyWith(amountPkr: 900, updatedAt: at(12)).toMap()
      ..remove('releases');
    await doc.set(old, SetOptions(merge: true));
    expect((await doc.get()).data()!['releases'], before);
    expect((await cloud()).releases.used, 1);
  });

  test('undoing a release reaches the cloud', () async {
    final one = released(base, 10);
    await doc.set(one.toMap());
    final undone = one.copyWith(
      updatedAt: at(11),
      releases: one.releases.undoLast(at(11)),
    );
    expect(await service.saveProject(undone), isNull);
    expect((await cloud()).releases.used, 0);
  });

  test('a newer copy in the cloud still wins as a whole', () async {
    final newer = released(base, 12).copyWith(appName: 'Newer');
    await doc.set(newer.toMap());
    final result = await service.saveProject(
      base.copyWith(appName: 'Older', updatedAt: at(11)),
    );
    expect(result!.appName, 'Newer');
    expect((await cloud()).toMap(), newer.toMap());
  });
}
