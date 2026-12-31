import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:digital_munshi/cache/chat/chat_store.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/services/chat_sync.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _chat = 'a_b';
final _t0 = DateTime(2026, 12, 14, 10);
DateTime _at(int min) => _t0.add(Duration(minutes: min));
Timestamp _ts(int min) => Timestamp.fromDate(_at(min));

/// A message as Firestore has it.
Map<String, dynamic> _message(
  String id, {
  String by = 'b',
  int min = 0,
  String text = 'hi',
}) => {
  'id': id,
  'senderId': by,
  'type': ChatMessageType.text,
  'text': text,
  'createdAt': _ts(min),
  'updatedAt': _ts(min),
  'sentAt': _ts(min),
  'expireAt': Timestamp.fromDate(_at(min).add(const Duration(days: 30))),
};

/// The chat document, its summary naming [lastId] at [lastMin].
Map<String, dynamic> _chatDoc({
  required String lastId,
  required int lastMin,
  String lastText = 'hi',
  int changedMin = 0,
  int count = 1,
}) => {
  'members': ['a', 'b'],
  'businessId': 'shop',
  'retentionDays': 0,
  'lastMessage': {
    'id': lastId,
    'type': ChatMessageType.text,
    'text': lastText,
    'senderId': 'b',
    'at': _ts(lastMin),
  },
  'lastMessageAt': _ts(lastMin),
  'changedAt': _ts(changedMin),
  'messageCount': count,
};

/// Waits for [check] to hold (the sync works in the background).
Future<void> _until(FutureOr<bool> Function() check) async {
  final end = DateTime.now().add(const Duration(seconds: 5));
  while (!await check()) {
    if (DateTime.now().isAfter(end)) fail('Timed out waiting');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  late FakeFirebaseFirestore db;
  late ChatStore store;
  late ChatSync sync;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    db = FakeFirebaseFirestore();
    store = ChatStore(
      'a',
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
  });

  tearDown(() async {
    await sync.dispose();
    await store.close();
  });

  CollectionReference<Map<String, dynamic>> messages() =>
      db.collection(chatsCollection).doc(_chat).collection(messagesCollection);

  /// This phone already has [m1] and is caught up to it.
  Future<void> phoneHasM1() async {
    await store.saveChat(_chat, {
      'members': ['a', 'b'],
      'businessId': 'shop',
    });
    await store.ingest(_chat, [(id: 'm1', data: _message('m1'))]);
    await store.saveSync(
      _chat,
      synced: true,
      cursor: _at(0).millisecondsSinceEpoch,
      syncedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await messages().doc('m1').set(_message('m1'));
  }

  ChatPreview? shown() =>
      sync.current?.where((c) => c.id == _chat).firstOrNull?.lastMessage;

  test(
    'the list shows the server\'s newer message until it arrives here',
    () async {
      await phoneHasM1();
      // The server's summary already names m2 (the push came), but this
      // phone hasn't fetched it yet.
      await db
          .collection(chatsCollection)
          .doc(_chat)
          .set(
            _chatDoc(lastId: 'm2', lastMin: 5, lastText: 'newest', count: 2),
          );

      sync = ChatSync(me: 'a', store: store, db: db);
      await sync.start();
      await _until(() => shown()?.id == 'm2');
      expect(shown()!.text, 'newest');
      expect(
        sync.current!.single.activityAt,
        _at(5),
        reason: 'sorted by the newest message, not the one on the phone',
      );

      // It arrives, and I delete it for me: the one before shows, not the
      // server's summary.
      await store.ingest(_chat, [
        (id: 'm2', data: _message('m2', min: 5, text: 'newest')),
      ]);
      await store.hide(_chat, ['m2']);
      await _until(() => shown()?.id == 'm1');
    },
  );

  test('the server\'s summary isn\'t shown for a cleared chat', () async {
    await phoneHasM1();
    await store.ingest(_chat, [(id: 'm2', data: _message('m2', min: 5))]);
    await store.clear(_chat); // cleared up to m2
    await db
        .collection(chatsCollection)
        .doc(_chat)
        .set(_chatDoc(lastId: 'm2', lastMin: 5, changedMin: 5, count: 2));

    sync = ChatSync(me: 'a', store: store, db: db);
    await sync.start();
    await _until(() => sync.current?.isNotEmpty == true);
    // Let the reads after the chat's snapshot finish.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(shown(), isNull);
  });

  test(
    'my message whose server copy never came back is fetched by id',
    () async {
      await phoneHasM1();
      // p1 went out (the server took it) but its copy never came back.
      await store.addPending(
        _chat,
        ChatMessage.newDoc(
          id: 'p1',
          senderId: 'a',
          type: ChatMessageType.text,
          text: 'mine',
          retentionDays: 0,
          now: _at(1),
        ),
      );
      await store.setStatus(_chat, 'p1', ChatSendStatus.sent);
      await messages().doc('p1').set(_message('p1', by: 'a', min: 2));
      // Nothing changed since this phone's last fetch.
      await db
          .collection(chatsCollection)
          .doc(_chat)
          .set(_chatDoc(lastId: 'p1', lastMin: 2, count: 2));

      sync = ChatSync(me: 'a', store: store, db: db);
      await sync.start();
      await _until(
        () async => (await store.unconfirmed(_chat, now: _at(1))).isEmpty,
      );
      final p1 = (await store.newest(_chat, 10)).first;
      expect(p1.id, 'p1');
      expect(p1.createdAt, _at(2), reason: 'the server\'s time: ticks work');
    },
  );

  test('fetches a new message of a chat that isn\'t open', () async {
    await phoneHasM1();
    // Last fetched long ago: nothing may look missed because of that.
    await store.saveSync(_chat, syncedAt: 0);
    final chat = db.collection(chatsCollection).doc(_chat);
    await chat.set(_chatDoc(lastId: 'm1', lastMin: 0));
    sync = ChatSync(me: 'a', store: store, db: db);
    await sync.start();
    await _until(() => sync.isCaughtUp(_chat));
    final arrived = store.arrivals.first;
    await messages().doc('m2').set(_message('m2', min: 3));
    await chat.set(_chatDoc(lastId: 'm2', lastMin: 3, changedMin: 3, count: 2));
    expect((await arrived).single.message.id, 'm2');

    // Two grey ticks for the sender, written once.
    await _until(
      () async => ((await chat.get()).data()!['deliveredAt'] as Map?) != null,
    );
    expect((await chat.get()).data()!['deliveredAt'], {'a': _ts(3)});
    expect((await store.newest(_chat, 10)).map((m) => m.id), ['m2', 'm1']);
  }, timeout: const Timeout(Duration(seconds: 10)));
}
