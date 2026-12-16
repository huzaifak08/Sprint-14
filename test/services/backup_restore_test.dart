import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:digital_munshi/cache/chat/chat_store.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/services/chat_backup/backup_crypto.dart';
import 'package:digital_munshi/services/chat_backup/backup_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'backup_engine_test.dart' show FakeRemote;

const _uid = 'a';
const _chat = 'a_b';
final _sent = DateTime(2026, 12, 15, 9);

Map<String, dynamic> _doc(
  String id, {
  String text = '',
  Duration? disappearsIn,
}) {
  final at = Timestamp.fromDate(_sent);
  return {
    'id': id,
    'senderId': 'b',
    'type': ChatMessageType.text,
    'text': text.isEmpty ? 'hello $id' : text,
    'createdAt': at,
    'updatedAt': at,
    'sentAt': at,
    'expireAt': Timestamp.fromDate(_sent.add(const Duration(days: 30))),
    if (disappearsIn != null)
      'disappearAt': Timestamp.fromDate(_sent.add(disappearsIn)),
  };
}

void main() {
  late Directory dir;
  late Directory media;
  late ChatStore source;
  late FakeRemote remote;
  late List<int> key;
  late BackupHeader header;
  const secret = 'correct horse battery';
  final cheap = BackupKdf.forPassword(memoryKiB: 64, iterations: 1);
  final later = _sent.add(const Duration(days: 5));

  setUpAll(sqfliteFfiInit);

  ChatStore newStore(String name) =>
      ChatStore(_uid, factory: databaseFactoryFfi, path: '${dir.path}/$name');

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('backup_restore_test');
    media = Directory('${dir.path}/media');
    source = newStore('source.db');
    await source.saveChat(_chat, {
      'members': ['a', 'b'],
      'businessId': 'shop',
    });
    await source.ingest(_chat, [
      for (final id in ['m1', 'm2', 'm3']) (id: id, data: _doc(id)),
      // Gone a day after it was sent: past by the time it's restored.
      (id: 'd1', data: _doc('d1', disappearsIn: const Duration(days: 1))),
      (id: 'd7', data: _doc('d7', disappearsIn: const Duration(days: 7))),
    ]);
    // Never reached the server.
    await source.addPending(_chat, {
      ..._doc('p1'),
      'createdAt': null,
      'sentAt': _sent.millisecondsSinceEpoch,
    });
    final photo = File('${media.path}/$_chat/m1/photo.jpg');
    await photo.create(recursive: true);
    await photo.writeAsBytes(List.generate(3000, (i) => i % 251));

    remote = FakeRemote();
    key = BackupCrypto.newDataKey();
    header = await BackupHeader.create(
      uid: _uid,
      dataKey: key,
      secret: secret,
      kdf: cheap,
    );
    await ChatBackupEngine(
      uid: _uid,
      store: source,
      mediaRoot: media,
      remote: remote,
      header: header,
      dataKey: key,
      temp: Directory('${dir.path}/tmp'),
    ).run();
  });

  tearDown(() async {
    await source.close();
    await dir.delete(recursive: true);
  });

  ChatRestoreEngine restorer(ChatStore store, {List<int>? withKey}) =>
      ChatRestoreEngine(
        uid: _uid,
        store: store,
        remote: remote,
        dataKey: withKey ?? key,
        temp: Directory('${dir.path}/restore_tmp'),
      );

  Future<List<String>> ids(ChatStore store) async =>
      (await store.newest(_chat, 100)).map((m) => m.id).toList()..sort();

  test('backup and restore round trip, media after the text', () async {
    final target = newStore('new.db');
    addTearDown(target.close);
    // A new phone: the password opens the backup.
    final opened = await header.unwrap(_uid, secret);
    final engine = restorer(target, withKey: opened);
    final (manifest, index) = await engine.read();
    expect(manifest.header.wrappedKey, header.wrappedKey);

    final added = await engine.restoreHistory(index, now: later);
    // Expired disappearing (d1) and never-sent (p1) messages stay out.
    expect(added, (chats: 1, messages: 4));
    expect(await ids(target), ['d7', 'm1', 'm2', 'm3']);
    expect((await target.newest(_chat, 100)).first.text, startsWith('hello'));
    // Closed and not fetched: the server's copy is fetched in full if it
    // still has the chat.
    final chat = (await target.chat(_chat))!;
    expect(chat.archived, isTrue);
    expect(chat.synced, isFalse);

    // Restoring again adds nothing.
    expect(await restorer(target).restoreHistory(index, now: later), (
      chats: 0,
      messages: 0,
    ));

    final restoredMedia = Directory('${dir.path}/media2');
    final got = <String>[];
    final done = await engine.restoreMedia(
      index,
      mediaRoot: restoredMedia,
      onFile: (chatId, messageId, file) => got.add('$chatId/$messageId'),
    );
    expect(done, isTrue);
    expect(got, ['$_chat/m1']);
    expect(
      File('${restoredMedia.path}/$_chat/m1/photo.jpg').readAsBytesSync(),
      File('${media.path}/$_chat/m1/photo.jpg').readAsBytesSync(),
    );
    // Already there: not downloaded again.
    got.clear();
    await engine.restoreMedia(
      index,
      mediaRoot: restoredMedia,
      onFile: (c, m, _) => got.add(m),
    );
    expect(got, isEmpty);
  });

  test('a wrong password or key fails cleanly and changes nothing', () async {
    await expectLater(
      header.unwrap(_uid, 'wrong password'),
      throwsA(isA<BackupKeyError>()),
    );
    final target = newStore('new.db');
    addTearDown(target.close);
    await expectLater(
      restorer(target, withKey: BackupCrypto.newDataKey()).read(),
      throwsA(isA<BackupKeyChanged>()),
    );
    expect(await target.chats(), isEmpty);
    expect(await ids(target), isEmpty);
  });

  test('another account\'s history is refused', () async {
    final other = ChatStore(
      'someone-else',
      factory: databaseFactoryFfi,
      path: '${dir.path}/other.db',
    );
    addTearDown(other.close);
    final dump = File('${dir.path}/dump.gz');
    await source.dump(dump);
    await expectLater(other.restore(dump), throwsA(isA<FormatException>()));
    expect(await other.chats(), isEmpty);
  });

  test('merges without duplicates; the server\'s copy wins', () async {
    // The new phone already synced the chat: m2 was edited since.
    final target = newStore('new.db');
    addTearDown(target.close);
    await target.saveChat(_chat, {
      'members': ['a', 'b'],
      'businessId': 'shop',
    });
    await target.ingest(_chat, [
      (id: 'm2', data: _doc('m2', text: 'edited on the server')),
      (id: 'm4', data: _doc('m4')),
    ]);
    await target.saveSync(_chat, synced: true, cursor: 42, got: 2);

    final engine = restorer(target);
    final (_, index) = await engine.read();
    final added = await engine.restoreHistory(index, now: later);
    expect(added, (chats: 0, messages: 3)); // m1, m3, d7
    expect(await ids(target), ['d7', 'm1', 'm2', 'm3', 'm4']);
    final m2 = (await target.newest(
      _chat,
      100,
    )).firstWhere((m) => m.id == 'm2');
    expect(m2.text, 'edited on the server');
    // The phone's own chat row and sync state stay.
    final chat = (await target.chat(_chat))!;
    expect(chat.archived, isFalse);
    expect(chat.synced, isTrue);
    expect(chat.cursor, 42);
  });

  test('messages from before a chat was cleared here stay out', () async {
    final target = newStore('new.db');
    addTearDown(target.close);
    await target.saveChat(_chat, {
      'members': ['a', 'b'],
      'businessId': 'shop',
    });
    await target.ingest(_chat, [(id: 'm4', data: _doc('m4'))]);
    await target.clear(_chat); // up to m4, sent with the backup's ones
    final engine = restorer(target);
    final (_, index) = await engine.read();
    final added = await engine.restoreHistory(index, now: later);
    expect(added.messages, 0);
  });
}
