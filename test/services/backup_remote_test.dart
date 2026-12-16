import 'dart:convert';
import 'dart:io';
import 'package:digital_munshi/services/chat_backup/backup_remote.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late List<String> sentTokens;
  late List<String?> staleAsked;

  /// Drive answering 401 to [expired] tokens, and a file list otherwise.
  MockClient drive({Set<String> expired = const {}}) => MockClient((req) async {
    final token = req.headers['Authorization']!.replaceFirst('Bearer ', '');
    sentTokens.add(token);
    if (expired.contains(token)) {
      return http.Response(
        '{"error": {"code": 401, "message": "Invalid Credentials"}}',
        401,
        headers: {'www-authenticate': 'Bearer error="invalid_token"'},
      );
    }
    return http.Response(
      jsonEncode({
        'files': [
          {'id': 'f1', 'name': 'chat-backup-u.json', 'size': '12'},
        ],
      }),
      200,
      headers: {'content-type': 'application/json'},
    );
  });

  DriveTokenSource tokens(List<String> handOut) {
    var i = 0;
    return ({String? stale}) async {
      staleAsked.add(stale);
      return handOut[i++];
    };
  }

  setUp(() {
    sentTokens = [];
    staleAsked = [];
  });

  test('a refused token is replaced once and the call goes through', () async {
    final remote = DriveBackupRemote(
      tokens(['old', 'new']),
      client: drive(expired: {'old'}),
    );
    addTearDown(remote.close);

    final files = await remote.list();
    expect(files.single.id, 'f1');
    expect(sentTokens, ['old', 'new']);
    // The refused token is named, so it's cleared rather than handed back.
    expect(staleAsked, [null, 'old']);

    // The new token is kept for the next calls.
    await remote.list();
    expect(sentTokens, ['old', 'new', 'new']);
    expect(staleAsked, hasLength(2));
  });

  test('refused twice: the refusal reaches the caller', () async {
    final remote = DriveBackupRemote(
      tokens(['a', 'b']),
      client: drive(expired: {'a', 'b'}),
    );
    addTearDown(remote.close);

    await expectLater(
      remote.list(),
      throwsA(predicate(DriveBackupRemote.isAuthRefusal)),
    );
    expect(sentTokens, ['a', 'b']);
  });

  test('other failures are not retried', () async {
    var calls = 0;
    final remote = DriveBackupRemote(
      tokens(['t']),
      client: MockClient((_) async {
        calls++;
        throw const SocketException('offline');
      }),
    );
    addTearDown(remote.close);

    await expectLater(remote.list(), throwsA(isA<SocketException>()));
    expect(calls, 1);
  });
}
