import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:digital_munshi/cache/chat/chat_store.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _chat = 'a_b';
final _t0 = DateTime(2026, 12, 14, 10);

/// A message as Firestore sends it.
({String id, Map<String, dynamic> data}) _server(
  String id, {
  String by = 'b',
  int min = 0,
  String text = 'hi',
  int days = 0, // disappearing after; 0: Off
  Map<String, dynamic> extra = const {},
}) {
  final at = _t0.add(Duration(minutes: min));
  return (
    id: id,
    data: {
      'id': id,
      'senderId': by,
      'type': ChatMessageType.text,
      'text': text,
      'createdAt': Timestamp.fromDate(at),
      'updatedAt': Timestamp.fromDate(at),
      'sentAt': Timestamp.fromDate(at),
      'expireAt': Timestamp.fromDate(
        at.add(Duration(days: days > 0 ? days : 30)),
      ),
      if (days > 0)
        'disappearAt': Timestamp.fromDate(at.add(Duration(days: days))),
      ...extra,
    },
  );
}

void main() {
  late ChatStore store;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    store = ChatStore(
      'a',
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    await store.saveChat(_chat, {
      'members': ['a', 'b'],
      'businessId': 'shop',
    });
  });

  tearDown(() => store.close());

  test('server messages are stored once, newest first, and replaced', () async {
    expect(
      await store.ingest(_chat, [_server('m1'), _server('m2', min: 1)]),
      2,
    );
    // The same again (a re-fetch): nothing new, the edit is kept.
    expect(await store.ingest(_chat, [_server('m1', text: 'edited')]), 0);
    final newest = await store.newest(_chat, 10);
    expect(newest.map((m) => m.id), ['m2', 'm1']);
    expect(newest.last.text, 'edited');
    expect(newest.last.createdAt, _t0);
  });

  test('my message: waiting, sent, then the server copy', () async {
    final doc = ChatMessage.newDoc(
      id: 'p1',
      senderId: 'a',
      type: ChatMessageType.text,
      text: 'on its way',
      retentionDays: 30,
      now: _t0,
    );
    await store.addPending(_chat, doc);
    await store.ingest(_chat, [_server('m1', min: 5)]);
    var newest = await store.newest(_chat, 10);
    // Still waiting for a server time: shown last (newest).
    expect(newest.first.id, 'p1');
    expect(newest.first.status, ChatSendStatus.pending);
    await store.setStatus(_chat, 'p1', ChatSendStatus.sent);
    expect((await store.newest(_chat, 1)).first.status, ChatSendStatus.sent);
    // Arrives from the server: counted as new, placed by server time.
    expect(await store.ingest(_chat, [_server('p1', by: 'a', min: 1)]), 1);
    newest = await store.newest(_chat, 10);
    expect(newest.map((m) => m.id), ['m1', 'p1']);
    // A late "failed" can't override the server's copy.
    await store.setStatus(_chat, 'p1', ChatSendStatus.failed);
    newest = await store.newest(_chat, 10);
    expect(newest.last.status, ChatSendStatus.sent);
  });

  test('delete for me hides; clear empties and keeps it empty', () async {
    await store.ingest(_chat, [_server('m1'), _server('m2', min: 1)]);
    await store.hide(_chat, ['m2']);
    expect((await store.newest(_chat, 10)).map((m) => m.id), ['m1']);
    // A re-fetch doesn't bring it back.
    await store.ingest(_chat, [_server('m2', min: 1, text: 'again')]);
    expect((await store.newest(_chat, 10)).map((m) => m.id), ['m1']);

    await store.clear(_chat);
    expect(await store.newest(_chat, 10), isEmpty);
    // Older messages fetched again stay gone; newer ones show.
    await store.ingest(_chat, [_server('m1'), _server('m3', min: 2)]);
    expect((await store.newest(_chat, 10)).map((m) => m.id), ['m3']);
  });

  test('disappearing messages go; the others stay', () async {
    await store.ingest(_chat, [
      _server('short', days: 1),
      _server('month', min: 2, days: 30),
      _server('long', min: 1),
    ]);
    await store.purgeGone(_t0.add(const Duration(days: 40)));
    expect((await store.newest(_chat, 10)).map((m) => m.id), ['long']);
    expect(
      (await store.latest(_chat, _t0.add(const Duration(days: 40))))?.id,
      'long',
    );
  });

  test('my edit and delete show at once', () async {
    await store.ingest(_chat, [_server('m1', by: 'a')]);
    await store.patch(_chat, 'm1', {'text': 'fixed', 'editedAt': _t0});
    expect((await store.newest(_chat, 1)).first.isEdited, isTrue);
    await store.patch(_chat, 'm1', {
      'deletedAt': _t0,
      'text': '',
      'editedAt': null,
    });
    final m = (await store.newest(_chat, 1)).first;
    expect(m.isDeleted, isTrue);
    expect(m.isEdited, isFalse);
    // Nothing left to find.
    expect(await store.search('fixed'), isEmpty);
  });

  test('search: text, product and document names, any case', () async {
    await store.ingest(_chat, [
      _server('m1', text: 'Invoice for March'),
      _server(
        'm2',
        min: 1,
        text: '',
        extra: {
          'type': ChatMessageType.file,
          'file': {
            'path': 'p',
            'url': 'u',
            'name': 'Price_List.xlsx',
            'size': 4,
          },
        },
      ),
      _server('m3', min: 2, text: '100% sure'),
    ]);
    expect((await store.search('invoice')).single.message.id, 'm1');
    expect((await store.search('price_')).single.message.id, 'm2');
    // % and _ are matched as written.
    expect((await store.search('0%')).single.message.id, 'm3');
    expect(await store.search('zzz'), isEmpty);
    expect((await store.search('i')).first.chatId, _chat);
  });

  test(
    'archived chats are kept; one that comes back is fetched again',
    () async {
      await store.saveSync(_chat, cursor: 99, synced: true);
      await store.archive([_chat]);
      var c = await store.chat(_chat);
      expect(c!.archived, isTrue);
      expect(c.thread.archived, isTrue);
      await store.saveChat(_chat, {
        'members': ['a', 'b'],
        'businessId': 'other',
      });
      c = await store.chat(_chat);
      expect(c!.archived, isFalse);
      expect(c.synced, isFalse);
      expect(c.thread.businessId, 'other');
      await store.deleteChat(_chat);
      expect(await store.chat(_chat), isNull);
    },
  );

  test('a note for messages that disappeared before arriving', () async {
    await store.ingest(_chat, [_server('m1', min: 10)]);
    await store.addMissedNote(_chat, 3, _t0.add(const Duration(minutes: 9)));
    final newest = await store.newest(_chat, 10);
    expect(newest.map((m) => m.id), [
      'm1',
      'missed-${_t0.add(const Duration(minutes: 9)).millisecondsSinceEpoch}',
    ]);
    expect(newest.last.event, ChatEvent.missed);
    expect(newest.last.missed, 3);
  });

  test('changes are announced per chat', () async {
    final heard = <String>[];
    final sub = store.changes.listen(heard.add);
    await store.ingest(_chat, [_server('m1')]);
    await store.hide(_chat, ['m1']);
    await Future<void>.delayed(Duration.zero);
    expect(heard, [_chat, _chat]);
    await sub.cancel();
  });

  test('new arrivals and removals are announced (for media)', () async {
    final arrived = <String>[];
    final removed = <String>[];
    final subs = [
      store.arrivals.listen((a) => arrived.addAll(a.map((x) => x.message.id))),
      store.removals.listen((r) => removed.add('${r.chatId}:${r.ids}')),
    ];
    await store.ingest(_chat, [_server('m1'), _server('m2', min: 1)]);
    // Known already: not new.
    await store.ingest(_chat, [_server('m1', text: 'edited')]);
    await store.addPending(_chat, {
      'id': 'mine',
      'senderId': 'a',
      'type': ChatMessageType.text,
      'text': 'x',
      'sentAt': _t0.millisecondsSinceEpoch,
    });
    await store.ingest(_chat, [_server('mine', by: 'a', min: 2)]);
    await store.hide(_chat, ['m1']);
    await store.ingest(_chat, [
      _server('m2', min: 1, extra: {'deletedAt': Timestamp.fromDate(_t0)}),
    ]);
    await store.ingest(_chat, [_server('m3', min: 3, days: 1)]);
    await store.purgeGone(_t0.add(const Duration(days: 2)));
    await store.ingest(_chat, [_server('m4', min: 4)]);
    await store.clear(_chat);
    await store.deleteChat(_chat);
    await Future<void>.delayed(Duration.zero);
    expect(arrived, ['m1', 'm2', 'm3', 'm4']);
    expect(removed, [
      '$_chat:[m1]',
      '$_chat:[m2]',
      '$_chat:[m3]',
      // Cleared: everything left (hidden m1 included).
      predicate<String>(
        (s) => s.startsWith('$_chat:[') && s.contains('m4') && s.contains('m1'),
      ),
      '$_chat:null',
    ]);
    for (final s in subs) {
      await s.cancel();
    }
  });
}
