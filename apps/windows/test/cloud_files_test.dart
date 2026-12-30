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
    }
  });
}
