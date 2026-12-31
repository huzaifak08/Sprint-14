import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:digital_munshi_windows/files/cloud_files.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late http.Response answer;
  final asked = <http.Request>[];

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
    CloudFiles(
      token: () async => 'token',
      client: MockClient((request) async {
        asked.add(request);
        return answer;
      }),
    ).use();
  });
  setUp(asked.clear);

  // Through Firebase's own class, as the pages do.
  Reference photo() => FirebaseStorage.instanceFor(
    bucket: 'bucket.app',
  ).ref('users/u1/profile_pic.jpg');

  test('the link to a file', () async {
    answer = http.Response(jsonEncode({'downloadTokens': 'a-b,c'}), 200);
    expect(
      await photo().getDownloadURL(),
      'https://firebasestorage.googleapis.com/v0/b/bucket.app/o/'
      'users%2Fu1%2Fprofile_pic.jpg?alt=media&token=a-b',
    );
    expect(asked.single.headers['authorization'], 'Firebase token');
  });

  test('uploads the bytes as they are', () async {
    answer = http.Response('{}', 200);
    final bytes = Uint8List.fromList([0, 13, 10, 255, 45, 45]);
    final result = await photo().putData(
      bytes,
      SettableMetadata(contentType: 'image/png'),
    );
    expect(result.state, TaskState.success);
    expect(result.totalBytes, 6);
    final request = asked.single;
    expect(request.method, 'POST');
    expect(request.url.queryParameters['name'], 'users/u1/profile_pic.jpg');
    final body = latin1.decode(request.bodyBytes);
    expect(body, contains('"contentType":"image/png"'));
    expect(body, contains('\r\n\r\n${latin1.decode(bytes)}\r\n--'));
  });

  test('uploads a file from the disk, with progress', () async {
    answer = http.Response('{}', 200);
    final file = File('${Directory.systemTemp.createTempSync().path}/a.mp4')
      ..writeAsBytesSync(List.filled(200000, 7));
    final task = photo().putFile(file);
    final progress = <int>[];
    task.snapshotEvents.listen((s) => progress.add(s.bytesTransferred));
    expect((await task).state, TaskState.success);
    expect(progress.length, greaterThan(2));
    expect(progress.last, 200000);
    expect(asked.single.bodyBytes.length, asked.single.contentLength);
    expect(asked.single.contentLength, greaterThan(200000));
  });

  test('downloads a file to the disk', () async {
    answer = http.Response.bytes(List.filled(5000, 9), 200);
    final file = File('${Directory.systemTemp.createTempSync().path}/a.pdf');
    final result = await photo().writeToFile(file);
    expect(result.bytesTransferred, 5000);
    expect(file.readAsBytesSync(), List.filled(5000, 9));
    expect(asked.single.url.query, 'alt=media');
  });

  test('a stopped transfer says so', () async {
    HttpOverrides.global = null; // a real connection, on this PC
    // A server that never answers.
    final server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((_) {});
    addTearDown(() => server.close(force: true));
    final files = CloudFiles(token: () async => null, client: http.Client())
      ..useStorageEmulator('127.0.0.1', server.port).ignore();
    final task = files.ref('a.jpg').putData(Uint8List(10));
    final stopped = expectLater(
      task.onComplete,
      throwsA(
        isA<FirebaseException>().having((e) => e.code, 'code', 'canceled'),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(await task.cancel(), isTrue);
    await stopped;
    expect(await task.cancel(), isFalse);
  });

  test('deletes', () async {
    answer = http.Response('', 204);
    await photo().delete();
    expect(asked.single.method, 'DELETE');
  });

  test('a refusal is a Firebase error, as the pages expect', () async {
    for (final (status, code) in [
      (HttpStatus.notFound, 'object-not-found'),
      (HttpStatus.forbidden, 'unauthorized'),
    ]) {
      answer = http.Response('', status);
      final refused = throwsA(
        isA<FirebaseException>().having((e) => e.code, 'code', code),
      );
      await expectLater(photo().getDownloadURL(), refused);
      await expectLater(photo().delete(), refused);
      await expectLater(photo().putData(Uint8List(1)), refused);
      final file = File('${Directory.systemTemp.createTempSync().path}/a');
      await expectLater(photo().writeToFile(file), refused);
    }
  });
}
