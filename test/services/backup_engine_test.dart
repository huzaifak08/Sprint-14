import 'dart:convert';
import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:digital_munshi/cache/chat/chat_store.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/services/chat_backup/backup_crypto.dart';
import 'package:digital_munshi/services/chat_backup/backup_engine.dart';
import 'package:digital_munshi/services/chat_backup/backup_remote.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Drive's app-data folder, in memory.
class FakeRemote extends BackupRemote {
  final files = <String, ({String name, List<int> bytes})>{};
  var _next = 0;
  final uploads = <String>[];

  @override
  Future<List<RemoteFile>> list() async => [
    for (final e in files.entries)
      (id: e.key, name: e.value.name, bytes: e.value.bytes.length),
  ];

  @override
  Future<String> upload(String name, File file, {String? replaceId}) async {
    final id = replaceId ?? 'id${_next++}';
    files[id] = (name: name, bytes: await file.readAsBytes());
    uploads.add(name);
    return id;
  }

  @override
  Future<void> download(String id, File to) =>
      to.writeAsBytes(files[id]!.bytes);

  @override
  Future<void> delete(String id) async => files.remove(id);

  Iterable<String> get names => files.values.map((f) => f.name);
}

const _uid = 'a';
const _chat = 'a_b';

void main() {
  late Directory dir;
  late Directory media;
  late ChatStore store;
  late FakeRemote remote;
  late List<int> key;
  late BackupHeader header;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('backup_engine_test');
    media = Directory('${dir.path}/media');
    store = ChatStore(
      _uid,
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    await store.saveChat(_chat, {
      'members': ['a', 'b'],
      'businessId': 'shop',
    });
    final at = Timestamp.fromDate(DateTime(2026, 12, 15, 9));
    await store.ingest(_chat, [
      for (final id in ['m1', 'm2', 'm3'])
        (
          id: id,
          data: {
            'id': id,
            'senderId': 'b',
            'type': ChatMessageType.text,
            'text': 'hello $id',
            'createdAt': at,
            'updatedAt': at,
            'sentAt': at,
            'expireAt': at,
          },
        ),
    ]);
    remote = FakeRemote();
    key = BackupCrypto.newDataKey();
    header = await BackupHeader.create(
      uid: _uid,
      dataKey: key,
      secret: BackupCrypto.newRecoveryKey(),
      kdf: BackupKdf.forRecoveryKey(),
    );
  });

  tearDown(() async {
    await store.close();
    await dir.delete(recursive: true);
  });

  Future<void> addMedia(String messageId, String name, int size) async {
    final f = File('${media.path}/$_chat/$messageId/$name');
    await f.create(recursive: true);
    await f.writeAsBytes(List.filled(size, 7));
  }

  ChatBackupEngine engine({bool videos = false, BackupHeader? withHeader}) =>
      ChatBackupEngine(
        uid: _uid,
        store: store,
        mediaRoot: media,
        remote: remote,
        header: withHeader ?? header,
        dataKey: key,
        temp: Directory('${dir.path}/tmp'),
        includeVideos: videos,
      );

  Future<BackupIndex> index() async {
    final manifest = remote.files.values.firstWhere(
      (f) => f.name == BackupManifest.fileName(_uid),
    );
    final m = BackupManifest.fromJson(
      jsonDecode(utf8.decode(manifest.bytes)) as Map<String, dynamic>,
    );
    expect(m.header.wrappedKey, header.wrappedKey);
    return BackupIndex.open(_uid, m.index!, key);
  }

  test(
    'backs up the history and media, encrypted; then only what changed',
    () async {
      await addMedia('p1', 'photo.jpg', 100);
      await addMedia('v1', 'voice.m4a', 50);
      await addMedia('x1', 'video.mp4', 500);
      final progress = <({int done, int total})>[];
      final first = await ChatBackupEngine(
        uid: _uid,
        store: store,
        mediaRoot: media,
        remote: remote,
        header: header,
        dataKey: key,
        temp: Directory('${dir.path}/tmp'),
        onProgress: progress.add,
      ).run();
      expect(first.messages, 3);
      expect(first.files, 3); // history + photo + voice (no video)
      expect(progress.last.done, progress.last.total);

      var idx = await index();
      expect(idx.media.keys, unorderedEquals(['p1', 'v1']));
      expect(idx.messages, 3);

      // Nothing on Drive is readable without the key.
      for (final f in remote.files.values) {
        expect(
          utf8.decode(f.bytes, allowMalformed: true),
          isNot(contains('hello m1')),
        );
      }
      // The history decrypts to the store's dump.
      final h = remote.files[idx.history!.id]!;
      final sealed = File('${dir.path}/h.bin')..writeAsBytesSync(h.bytes);
      final plain = File('${dir.path}/h.gz');
      await BackupCrypto.decryptFile(
        sealed,
        plain,
        key,
        tag: idx.history!.name,
      );
      final lines = utf8
          .decode(gzip.decode(plain.readAsBytesSync()))
          .trim()
          .split('\n')
          .map((l) => jsonDecode(l) as Map<String, dynamic>)
          .toList();
      expect(lines.first['t'], 'header');
      expect(lines.where((l) => l['t'] == 'message').map((l) => l['id']), [
        'm1',
        'm2',
        'm3',
      ]);
      expect(lines.where((l) => l['t'] == 'chat'), hasLength(1));

      // Next time: a new photo, the voice note gone from the phone.
      final oldHistory = idx.history!.id;
      final photoId = idx.media['p1']!.id;
      await addMedia('p2', 'photo.jpg', 80);
      await Directory('${media.path}/$_chat/v1').delete(recursive: true);
      remote.uploads.clear();
      await engine().run();
      idx = await index();
      expect(idx.media.keys, unorderedEquals(['p1', 'p2']));
      expect(idx.media['p1']!.id, photoId); // not uploaded again
      expect(remote.files.containsKey(oldHistory), isFalse);
      // The new history, the new photo, and the manifest (twice).
      expect(remote.uploads.where((n) => n.startsWith('$_uid-')), hasLength(2));
      expect(remote.files, hasLength(4)); // manifest, history, 2 photos

      // Videos when asked.
      await engine(videos: true).run();
      expect((await index()).media.keys, contains('x1'));
      // And out again when not.
      await engine().run();
      expect((await index()).media.keys, isNot(contains('x1')));
    },
  );

  test(
    'leftovers are swept; other accounts\' backups are left alone',
    () async {
      final leftover = File('${dir.path}/l')..writeAsBytesSync([1]);
      await remote.upload('$_uid-m-leftover.bin', leftover);
      await remote.upload('other-m-x.bin', leftover);
      await remote.upload(BackupManifest.fileName('other'), leftover);
      await engine().run();
      expect(remote.names, isNot(contains('$_uid-m-leftover.bin')));
      expect(remote.names, contains('other-m-x.bin'));
      expect(remote.names, contains(BackupManifest.fileName('other')));
    },
  );

  test('a backup set up again elsewhere stops this phone', () async {
    await engine().run();
    final other = await BackupHeader.create(
      uid: _uid,
      dataKey: key,
      secret: BackupCrypto.newRecoveryKey(),
      kdf: BackupKdf.forRecoveryKey(),
    );
    await expectLater(
      engine(withHeader: other).run(),
      throwsA(isA<BackupKeyChanged>()),
    );
  });
}
