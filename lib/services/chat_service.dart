import 'dart:developer' as dev;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:uuid/uuid.dart';

/// Direct messages. Sending works offline: Firestore keeps the write on the
/// phone (shown with a clock) and uploads it when back online. Writes are
/// therefore not awaited for the server, only for local errors.
class ChatService {
  final FirebaseFirestore _db;
  ChatService([FirebaseFirestore? db]) : _db = db ?? FirebaseFirestore.instance;

  static const _uuid = Uuid();

  CollectionReference<Map<String, dynamic>> get _chats =>
      _db.collection(chatsCollection);

  CollectionReference<Map<String, dynamic>> _messages(String chatId) =>
      _chats.doc(chatId).collection(messagesCollection);

  /// Every chat [uid] is in, newest activity first.
  Stream<List<ChatThread>> streamChats(String uid) {
    return _chats
        .where('members', arrayContains: uid)
        .snapshots()
        .map(
          (snap) =>
              snap.docs.map((d) => ChatThread.fromMap(d.id, d.data())).toList()
                ..sort((a, b) => b.activityAt.compareTo(a.activityAt)),
        );
  }

  /// The latest [limit] messages, oldest first. Includes local, not yet
  /// uploaded messages (isPending).
  Stream<ChatMessages> streamMessages(String chatId, {int limit = 40}) {
    return _messages(chatId)
        .orderBy('createdAt', descending: true)
        .limit(limit)
        .snapshots(includeMetadataChanges: true)
        .map(
          (snap) => ChatMessages(
            snap.docs.map(ChatMessage.fromDoc).toList().reversed.toList(),
            fromCache: snap.metadata.isFromCache,
          ),
        );
  }

  /// The chat between [me] and [other], created through [businessId] (a
  /// business both belong to) if it doesn't exist yet. Needs a connection
  /// the first time.
  Future<String> openChat({
    required String me,
    required String other,
    required String businessId,
  }) async {
    final id = ChatThread.idFor(me, other);
    final ref = _chats.doc(id);
    final pair = [me, other]..sort();
    await _db.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (snap.exists) return;
      tx.set(ref, {
        'members': pair,
        'businessId': businessId,
        'createdBy': me,
        'createdAt': FieldValue.serverTimestamp(),
        'retentionDays': defaultChatRetentionDays,
      });
    });
    return id;
  }

  Future<void> _write(Future<void> Function() write, String what) async {
    try {
      await write();
    } catch (e) {
      dev.log('Chat $what failed: $e', name: 'ChatService');
      rethrow;
    }
  }

  /// Sends without waiting for the server; [onError] hears if it's refused.
  void _send(
    String chatId,
    Map<String, dynamic> doc, {
    void Function(Object error)? onError,
  }) {
    _messages(chatId).doc(doc['id'] as String).set(doc).catchError((Object e) {
      dev.log('Chat send failed: $e', name: 'ChatService');
      onError?.call(e);
    });
  }

  void sendText({
    required ChatThread chat,
    required String me,
    required String text,
    ReplyRef? replyTo,
    void Function(Object error)? onError,
  }) {
    _send(
      chat.id,
      ChatMessage.newDoc(
        id: _uuid.v4(),
        senderId: me,
        type: ChatMessageType.text,
        text: text,
        replyTo: replyTo,
        retentionDays: chat.retentionDays,
        now: DateTime.now(),
      ),
      onError: onError,
    );
  }

  void sendProduct({
    required ChatThread chat,
    required String me,
    required SharedProduct product,
    String text = '',
    void Function(Object error)? onError,
  }) {
    _send(
      chat.id,
      ChatMessage.newDoc(
        id: _uuid.v4(),
        senderId: me,
        type: ChatMessageType.product,
        product: product,
        text: text,
        retentionDays: chat.retentionDays,
        now: DateTime.now(),
      ),
      onError: onError,
    );
  }

  Future<void> editMessage(String chatId, String messageId, String text) =>
      _write(
        () => _messages(chatId).doc(messageId).update({
          'text': text,
          'editedAt': FieldValue.serverTimestamp(),
        }),
        'edit',
      );

  /// Blanks the message for both people (shown as "Message deleted").
  Future<void> deleteForEveryone(String chatId, String messageId) => _write(
    () => _messages(chatId).doc(messageId).update({
      'deletedAt': FieldValue.serverTimestamp(),
      'text': '',
      'product': FieldValue.delete(),
      'replyTo': FieldValue.delete(),
      'editedAt': FieldValue.delete(),
    }),
    'delete',
  );

  /// Hides the message on all of [me]'s devices only.
  Future<void> deleteForMe(String chatId, String messageId, String me) =>
      _write(
        () => _messages(chatId).doc(messageId).update({
          'hiddenFor': FieldValue.arrayUnion([me]),
        }),
        'hide',
      );

  /// Marks the chat read up to now for [me] (the other person sees it).
  Future<void> markRead(String chatId, String me) => _write(
    () => _chats.doc(chatId).update({
      'readAt.$me': FieldValue.serverTimestamp(),
      'unread.$me': 0,
    }),
    'read',
  );

  /// Changes how long messages are kept for both people, with a note in
  /// the chat. Applies to messages sent from now on.
  Future<void> setRetention(ChatThread chat, String me, int days) async {
    final batch = _db.batch();
    batch.update(_chats.doc(chat.id), {'retentionDays': days});
    final id = _uuid.v4();
    batch.set(
      _messages(chat.id).doc(id),
      ChatMessage.newDoc(
        id: id,
        senderId: me,
        type: ChatMessageType.system,
        event: ChatEvent.retention,
        days: days,
        retentionDays: days,
        now: DateTime.now(),
      ),
    );
    await _write(batch.commit, 'retention');
  }

  /// Deletes every message for both people, leaving a "cleared the chat"
  /// note. Needs a connection (it must see every message on the server).
  Future<void> clearChat(ChatThread chat, String me) async {
    final all = await _messages(
      chat.id,
    ).get(const GetOptions(source: Source.server));
    // A batch takes at most 500 writes; the note goes in the last one.
    const size = 450;
    for (var i = 0; i < all.docs.length; i += size) {
      final batch = _db.batch();
      for (final d in all.docs.skip(i).take(size)) {
        batch.delete(d.reference);
      }
      await batch.commit();
    }
    final id = _uuid.v4();
    await _messages(chat.id)
        .doc(id)
        .set(
          ChatMessage.newDoc(
            id: id,
            senderId: me,
            type: ChatMessageType.system,
            event: ChatEvent.cleared,
            retentionDays: chat.retentionDays,
            now: DateTime.now(),
          ),
        );
  }

  /// Tells the other person [me] is typing (or has stopped).
  void setTyping(String chatId, String me, bool typing) {
    _chats
        .doc(chatId)
        .update({
          'typing.$me': typing
              ? FieldValue.serverTimestamp()
              : FieldValue.delete(),
        })
        .catchError((_) {});
  }

  Future<void> setMuted(String chatId, String me, bool muted) => _write(
    () => _chats.doc(chatId).update({
      'mutedBy': muted
          ? FieldValue.arrayUnion([me])
          : FieldValue.arrayRemove([me]),
    }),
    'mute',
  );
}
