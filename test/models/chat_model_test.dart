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
    expect(m.canDeleteForEveryone('me'), isFalse);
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
  });

  test('the chat list hides a preview whose message has disappeared', () {
    final at = DateTime(2026, 12, 1);
    final chat = ChatThread(
      id: 'a_b',
      members: const ['a', 'b'],
      businessId: 'shop',
      retentionDays: 7,
      lastMessage: const ChatPreview(
        id: 'm',
        type: 'text',
        text: 'hi',
        senderId: 'a',
      ),
      lastMessageAt: at,
      unread: const {'b': 3},
    );
    // No expiry stored: the longest retention.
    expect(
      chat.visiblePreview('b', at.add(const Duration(days: 29))),
      isNotNull,
    );
    expect(chat.visiblePreview('b', at.add(const Duration(days: 31))), isNull);
    expect(chat.otherId('a'), 'b');
    expect(chat.unreadFor('b'), 3);
    expect(chat.unreadFor('a'), 0);
  });

  test('the preview follows its message\'s own expiry, not the setting', () {
    final at = DateTime(2026, 12, 1);
    final chat = ChatThread(
      id: 'a_b',
      members: const ['a', 'b'],
      businessId: 'shop',
      retentionDays: 30, // changed after the message was sent with 1 day
      lastMessage: ChatPreview(
        id: 'm',
        type: 'text',
        text: 'hi',
        senderId: 'a',
        at: at,
        expireAt: at.add(const Duration(days: 1)),
      ),
      lastMessageAt: at,
    );
    expect(
      chat.visiblePreview('b', at.add(const Duration(hours: 23))),
      isNotNull,
    );
    expect(chat.visiblePreview('b', at.add(const Duration(hours: 25))), isNull);
  });

  test('someone who hid the latest message sees their own preview', () {
    final chat = ChatThread.fromMap('a_b', {
      'members': ['a', 'b'],
      'lastMessage': {
        'id': 'm2',
        'type': 'text',
        'text': 'new',
        'senderId': 'a',
      },
      'previewFor': {
        'b': {'id': 'm1', 'type': 'text', 'text': 'old', 'senderId': 'a'},
        'a': <String, dynamic>{},
      },
    });
    expect(chat.previewOf('b')!.text, 'old');
    expect(chat.previewOf('a'), isNull);
    final other = ChatThread.fromMap('a_c', {
      'members': ['a', 'c'],
      'lastMessage': {
        'id': 'm2',
        'type': 'text',
        'text': 'new',
        'senderId': 'a',
      },
    });
    expect(other.previewOf('c')!.text, 'new');
  });

  test('a message past its expiry is hidden before the server deletes it', () {
    final now = DateTime(2026, 12, 14, 12);
    final m = ChatMessage(
      id: 'm',
      senderId: 'a',
      type: ChatMessageType.text,
      sentAt: now.subtract(const Duration(days: 2)),
      expireAt: now.subtract(const Duration(minutes: 1)),
    );
    expect(m.isExpiredAt(now), isTrue);
    expect(m.isExpiredAt(now.subtract(const Duration(hours: 1))), isFalse);
  });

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
}
