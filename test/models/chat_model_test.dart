import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:digital_munshi/models/chat_model.dart';

ChatMessage _msg({
  String by = 'me',
  String type = ChatMessageType.text,
  DateTime? at,
  DateTime? deletedAt,
  String text = 'hi',
}) => ChatMessage(
  id: 'm1',
  senderId: by,
  type: type,
  text: text,
  createdAt: at,
  sentAt: at ?? DateTime(2026, 12, 13, 10),
  deletedAt: deletedAt,
);

void main() {
  test('one chat per pair, whoever opens it', () {
    expect(ChatThread.idFor('b', 'a'), 'a_b');
    expect(ChatThread.idFor('a', 'b'), 'a_b');
  });

  test('a block closes the chat for both, kept in the history', () {
    ChatThread chat(List<String>? by) => ChatThread.fromMap('a_b', {
      'members': ['a', 'b'],
      'blockedBy': ?by,
    });
    expect(chat(null).isOpen, isTrue);
    expect(chat([]).isOpen, isTrue);
    final blocked = chat(['a']).copyWith(clearLast: true);
    expect(blocked.isOpen, isFalse);
    expect(blocked.isBlockedBy('a'), isTrue);
    expect(blocked.isBlockedBy('b'), isFalse);
    expect(chat(null).copyWith(archived: true).isOpen, isFalse);
  });

  test('only the sender edits text, within an hour', () {
    final sent = DateTime(2026, 12, 13, 10);
    final m = _msg(at: sent);
    expect(m.canEdit('me', sent.add(const Duration(minutes: 59))), isTrue);
    expect(m.canEdit('me', sent.add(const Duration(minutes: 61))), isFalse);
    expect(m.canEdit('you', sent), isFalse);
    expect(
      _msg(at: sent, type: ChatMessageType.product).canEdit('me', sent),
      isFalse,
    );
    expect(_msg(at: sent, deletedAt: sent).canEdit('me', sent), isFalse);
  });

  test('deleted messages read as deleted, never as edited', () {
    final m = _msg(deletedAt: DateTime(2026, 12, 13));
    expect(m.snippet, 'Message deleted');
    expect(m.isEdited, isFalse);
    expect(m.canDeleteForEveryone('me', DateTime(2026, 12, 13)), isFalse);
  });

  test('delete for everyone: my sent message, within 2 days', () {
    final sent = DateTime(2026, 12, 13, 10);
    final m = _msg(at: sent);
    expect(
      m.canDeleteForEveryone('me', sent.add(const Duration(days: 1))),
      isTrue,
    );
    expect(
      m.canDeleteForEveryone('me', sent.add(const Duration(hours: 48))),
      isFalse,
    );
    expect(m.canDeleteForEveryone('you', sent), isFalse);
    final waiting = ChatMessage(
      id: 'p',
      senderId: 'me',
      type: ChatMessageType.text,
      sentAt: sent,
      status: ChatSendStatus.pending,
    );
    expect(waiting.canDeleteForEveryone('me', sent), isFalse);
  });

  test('new messages expire after the chat\'s retention', () {
    final now = DateTime(2026, 12, 13, 10);
    final doc = ChatMessage.newDoc(
      id: 'x',
      senderId: 'me',
      type: ChatMessageType.text,
      text: 'hi',
      retentionDays: 7,
      now: now,
    );
    expect(
      (doc['expireAt'] as Timestamp).toDate(),
      now.add(const Duration(days: 7)),
    );
    expect(doc.containsKey('product'), isFalse);
    expect(doc.containsKey('replyTo'), isFalse);
    expect(doc['createdAt'], isA<FieldValue>());
    expect(doc['updatedAt'], isA<FieldValue>());
  });

  test('ticks: clock, error, one grey, two grey, two blue', () {
    final t = DateTime(2026, 12, 14, 10);
    ChatMessage mine({DateTime? at, ChatSendStatus s = ChatSendStatus.sent}) =>
        ChatMessage(
          id: 'm',
          senderId: 'a',
          type: ChatMessageType.text,
          sentAt: t,
          createdAt: at,
          status: s,
        );
    ChatThread chat({DateTime? delivered, DateTime? read}) => ChatThread(
      id: 'a_b',
      members: const ['a', 'b'],
      businessId: 'shop',
      deliveredAt: {'b': ?delivered},
      readAt: {'b': ?read},
    );
    expect(
      chat().tickOf(mine(s: ChatSendStatus.pending), 'b'),
      ChatTick.pending,
    );
    expect(chat().tickOf(mine(s: ChatSendStatus.failed), 'b'), ChatTick.failed);
    // Accepted by the server, time not back yet.
    expect(chat().tickOf(mine(), 'b'), ChatTick.sent);
    expect(chat().tickOf(mine(at: t), 'b'), ChatTick.sent);
    final later = t.add(const Duration(seconds: 5));
    expect(chat(delivered: t).tickOf(mine(at: t), 'b'), ChatTick.delivered);
    expect(chat(delivered: t).tickOf(mine(at: later), 'b'), ChatTick.sent);
    // Read implies delivered.
    expect(chat(read: later).tickOf(mine(at: t), 'b'), ChatTick.read);
    expect(
      chat(delivered: later, read: t).tickOf(mine(at: later), 'b'),
      ChatTick.delivered,
    );
  });

  test('only disappearing messages go; with Off they stay here', () {
    final sent = DateTime(2026, 12, 1);
    ChatMessage kept(int days, {int driftSecs = 0, DateTime? createdAt}) =>
        ChatMessage(
          id: 'm',
          senderId: 'a',
          type: ChatMessageType.text,
          sentAt: sent,
          createdAt: createdAt,
          expireAt: sent.add(
            Duration(days: days > 0 ? days : 30, seconds: driftSecs),
          ),
          disappearAt: days > 0
              ? sent.add(Duration(days: days, seconds: driftSecs))
              : null,
        );
    expect(kept(0).retentionDays, 0);
    expect(kept(1).retentionDays, 1);
    expect(kept(7, driftSecs: -3).retentionDays, 7);
    expect(kept(30).retentionDays, 30);
    final later = sent.add(const Duration(days: 40));
    expect(kept(1).isGoneAt(sent.add(const Duration(hours: 23))), isFalse);
    expect(kept(1).isGoneAt(sent.add(const Duration(hours: 25))), isTrue);
    expect(kept(7).isGoneAt(later), isTrue);
    expect(kept(30).isGoneAt(later), isTrue);
    expect(kept(0).isGoneAt(later), isFalse);
    expect(kept(0).disappears, isFalse);
    // Once on the server, its clock decides (the sender's was 2 h fast).
    final server = sent.subtract(const Duration(hours: 2));
    final m = kept(1, createdAt: server);
    expect(m.disappearsAt, server.add(const Duration(days: 1)));
    expect(m.isGoneAt(sent.add(const Duration(hours: 23))), isTrue);
  });

  test('a new message: Off is held 30 days on the server only', () {
    final now = DateTime(2026, 12, 1);
    Map<String, dynamic> doc(int days) => ChatMessage.newDoc(
      id: 'm',
      senderId: 'a',
      type: ChatMessageType.text,
      text: 'hi',
      retentionDays: days,
      now: now,
    );
    expect(
      (doc(0)['expireAt'] as Timestamp).toDate(),
      now.add(const Duration(days: 30)),
    );
    expect(doc(0).containsKey('disappearAt'), isFalse);
    expect(doc(7)['disappearAt'], doc(7)['expireAt']);
    expect(retentionLabel(0), 'Off');
    expect(
      retentionEventText('You', 0),
      'You turned off disappearing messages',
    );
    expect(
      retentionEventText('Sara', 1),
      'Sara set messages to disappear after 24 hours',
    );
  });

  test(
    'stored copies: times as milliseconds, pending server values left out',
    () {
      final at = DateTime(2026, 12, 14, 10);
      final doc = ChatMessage.newDoc(
        id: 'm1',
        senderId: 'a',
        type: ChatMessageType.text,
        text: 'hi',
        retentionDays: 7,
        now: at,
      );
      final json =
          chatJson({...doc, 'createdAt': Timestamp.fromDate(at)})
              as Map<String, dynamic>;
      expect(json['createdAt'], at.millisecondsSinceEpoch);
      expect(json.containsKey('updatedAt'), isFalse); // still a FieldValue
      final back = ChatMessage.fromMap('m1', json);
      expect(back.createdAt, at);
      expect(back.sentAt, at);
      expect(back.expireAt, at.add(const Duration(days: 7)));
      expect(back.retentionDays, 7);
      final chat = ChatThread.fromMap('a_b', {
        'members': ['a', 'b'],
        'deliveredAt': {'b': at.millisecondsSinceEpoch},
        'changedAt': Timestamp.fromDate(at),
        'messageCount': 4,
      });
      expect(chat.deliveredAt['b'], at);
      expect(chat.changedAt, at);
      expect(chat.messageCount, 4);
      expect(ChatPreview.of(back).text, 'hi');
    },
  );

  test('photo messages: stored shape, snippet and reply preview', () {
    const image = ChatImage(
      path: 'chats/a_b/m1',
      url: 'https://x',
      width: 1280,
      height: 960,
      thumb: 'abc',
    );
    expect(image.aspectRatio, closeTo(1.333, 0.01));
    expect(ChatImage.fromMap(image.toMap()).path, 'chats/a_b/m1');
    final doc = ChatMessage.newDoc(
      id: 'm1',
      senderId: 'a',
      type: ChatMessageType.image,
      image: image,
      retentionDays: 7,
      now: DateTime(2026, 12, 14),
    );
    expect((doc['image'] as Map)['width'], 1280);
    final photo = ChatMessage(
      id: 'm1',
      senderId: 'a',
      type: ChatMessageType.image,
      image: image,
      sentAt: DateTime(2026, 12, 14),
    );
    expect(photo.snippet, 'Photo');
    expect(photo.canEdit('a', DateTime(2026, 12, 14)), isFalse);
    final reply = ReplyRef.of(photo);
    expect(reply.thumb, 'abc');
    expect(reply.toMap()['thumb'], 'abc');
    expect(ReplyRef.of(_msg()).toMap().containsKey('thumb'), isFalse);
    final captioned = ChatMessage(
      id: 'm2',
      senderId: 'a',
      type: ChatMessageType.image,
      image: image,
      text: 'New stock',
      sentAt: DateTime(2026, 12, 14),
    );
    expect(captioned.snippet, 'New stock');
  });

  test('reply quotes keep their own short copy of the text', () {
    final long = _msg(text: 'x' * 500);
    expect(ReplyRef.of(long).text.length, 200);
    final product = SharedProduct.fromMap(const {
      'productId': 'p',
      'title': 'Shirt',
      'price': 1200,
    });
    expect(product.price, 1200.0);
    expect(product.toMap().containsKey('cost'), isFalse);
  });

  group('new messages divider', () {
    final t0 = DateTime(2026, 12, 14, 10);
    ChatMessage at(String id, String by, int min) => ChatMessage(
      id: id,
      senderId: by,
      type: ChatMessageType.text,
      text: id,
      createdAt: t0.add(Duration(minutes: min)),
      sentAt: t0.add(Duration(minutes: min)),
    );
    final msgs = [
      at('a', 'you', 0),
      at('b', 'you', 1),
      at('c', 'you', 2),
      at('d', 'you', 5),
      at('e', 'you', 6),
      at('f', 'you', 7),
    ];

    test('only messages after my read time, whatever the server count', () {
      final unread = unreadSince(
        msgs,
        me: 'me',
        readAt: t0.add(const Duration(minutes: 3)),
        count: 4, // a server count a moment behind
      );
      expect(unread.map((m) => m.id), ['d', 'e', 'f']);
    });

    test('my own reply marks everything before it as read', () {
      final withReply = [...msgs.take(4), at('r', 'me', 5), ...msgs.skip(4)];
      final unread = unreadSince(withReply, me: 'me', readAt: t0, count: 5);
      expect(unread.map((m) => m.id), ['e', 'f']);
    });

    test('a chat never opened uses the server count', () {
      expect(
        unreadSince(msgs, me: 'me', readAt: null, count: 2).map((m) => m.id),
        ['e', 'f'],
      );
      expect(unreadSince(msgs, me: 'me', readAt: null, count: 0), isEmpty);
    });
  });

  test('voice notes: clock, snippet, waveform and round trip', () {
    expect(voiceClock(0), '0:00');
    expect(voiceClock(7400), '0:07');
    expect(voiceClock(72000), '1:12');

    final voice = ChatVoice(
      path: 'chats/a_b/m1',
      url: 'https://x/v',
      durationMs: 7400,
      waveform: const [10, 50, 100],
    );
    final m = ChatMessage(
      id: 'm1',
      senderId: 'a',
      type: ChatMessageType.voice,
      voice: voice,
      sentAt: DateTime(2026, 12, 14),
    );
    expect(m.snippet, 'Voice message (0:07)');
    expect(m.canEdit('a', DateTime(2026, 12, 14)), isFalse);

    final back = ChatVoice.fromMap({
      ...voice.toMap(),
      'waveform': [10, 50, 150, 'x'],
    });
    expect(back.durationMs, 7400);
    expect(back.waveform, [10, 50, 100]);

    expect(ChatVoice.waveformOf(const []), isEmpty);
    final bars = ChatVoice.waveformOf(
      List.generate(100, (i) => i == 3 ? 1.0 : 0.1),
      bars: 10,
    );
    expect(bars.length, 10);
    expect(bars.first, 100); // a short burst still shows
    expect(bars.last, 10);
    expect(ChatVoice.waveformOf(const [0.5], bars: 4), [50, 50, 50, 50]);
  });

  test('videos: snippet, shape, reply poster and round trip', () {
    const video = ChatVideo(
      path: 'chats/a_b/m1',
      url: 'https://x/v',
      width: 540,
      height: 960,
      durationMs: 42000,
      poster: 'cG9zdGVy',
    );
    final m = ChatMessage(
      id: 'm1',
      senderId: 'a',
      type: ChatMessageType.video,
      video: video,
      sentAt: DateTime(2026, 12, 14),
    );
    expect(m.snippet, 'Video');
    expect(video.aspectRatio, closeTo(0.5625, 1e-9));
    expect(
      const ChatVideo(
        path: '',
        url: '',
        width: 0,
        height: 0,
        durationMs: 1,
      ).aspectRatio,
      closeTo(16 / 9, 1e-9),
    );
    final reply = ReplyRef.of(m);
    expect(reply.type, ChatMessageType.video);
    expect(reply.thumb, 'cG9zdGVy');
    final back = ChatVideo.fromMap(video.toMap());
    expect(back.durationMs, 42000);
    expect(back.poster, 'cG9zdGVy');
    final doc = ChatMessage.newDoc(
      id: 'm1',
      senderId: 'a',
      type: ChatMessageType.video,
      video: video,
      text: 'Look',
      retentionDays: 7,
      now: DateTime(2026, 12, 14),
    );
    expect((doc['video'] as Map)['width'], 540);
    expect(doc.containsKey('image'), isFalse);
  });

  test('documents: kinds, size label, snippet and round trip', () {
    expect(ChatFile.allowed('Report.PDF'), isTrue);
    expect(ChatFile.allowed('sheet.xlsx'), isTrue);
    expect(ChatFile.allowed('app.apk'), isFalse);
    expect(ChatFile.allowed('pdf'), isFalse);
    expect(fileSizeLabel(500), '500 B');
    expect(fileSizeLabel(2048), '2 KB');
    expect(fileSizeLabel(3565158), '3.4 MB');
    expect(fileSizeLabel(20 * 1024 * 1024), '20 MB');

    const file = ChatFile(
      path: 'chats/a_b/d1',
      url: 'https://x/d',
      name: 'Price list.XLSX',
      size: 2048,
    );
    expect(file.extension, 'xlsx');
    final m = ChatMessage(
      id: 'd1',
      senderId: 'a',
      type: ChatMessageType.file,
      file: file,
      sentAt: DateTime(2026, 12, 14),
    );
    expect(m.snippet, 'Price list.XLSX');
    expect(ReplyRef.of(m).text, 'Price list.XLSX');
    final back = ChatFile.fromMap(file.toMap());
    expect(back.name, 'Price list.XLSX');
    expect(back.size, 2048);
  });

  group('call entries', () {
    ChatCall call(String outcome, {int ms = 0}) =>
        ChatCall(callId: 'c1', outcome: outcome, durationMs: ms);

    test('caller labels', () {
      expect(
        call('completed', ms: 192000).labelFor(mine: true),
        'Outgoing call · 3:12',
      );
      expect(call('missed').labelFor(mine: true), 'No answer');
      expect(call('declined').labelFor(mine: true), 'Declined');
      expect(call('busy').labelFor(mine: true), 'Busy');
      expect(call('cancelled').labelFor(mine: true), 'Cancelled call');
    });

    test('callee labels', () {
      expect(
        call('completed', ms: 3725000).labelFor(mine: false),
        'Incoming call · 1:02:05',
      );
      for (final o in ['missed', 'cancelled', 'busy']) {
        expect(call(o).labelFor(mine: false), 'Missed voice call');
        expect(call(o).missedFor(mine: false), isTrue);
      }
      expect(call('declined').labelFor(mine: false), 'Declined call');
      expect(call('completed').missedFor(mine: false), isFalse);
      expect(call('missed').missedFor(mine: true), isFalse);
    });

    test('a server call entry parses and stays out of reply and delete', () {
      final m = ChatMessage.fromMap('m1', {
        'senderId': 'them',
        'type': 'call',
        'text': '',
        'call': {
          'callId': 'c1',
          'callType': 'audio',
          'outcome': 'completed',
          'durationMs': 65000,
          'startedAt': 1765000000000,
        },
        'createdAt': 1765000065000,
        'sentAt': 1765000065000,
      });
      expect(m.isCall, isTrue);
      expect(m.call!.outcome, 'completed');
      expect(m.call!.duration, const Duration(seconds: 65));
      expect(m.snippet, 'Voice call · 1:05');
      expect(m.canDeleteForEveryone('them', m.time), isFalse);
      final p = ChatPreview.of(m);
      expect(p.call, m.call);
      expect(p.call!.labelFor(mine: false), 'Incoming call · 1:05');
    });
  });
}
