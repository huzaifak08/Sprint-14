import 'dart:async';
import 'dart:developer' as dev;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:digital_munshi/cache/chat/chat_store.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/services/chat_notifications.dart';
import 'package:uuid/uuid.dart';

/// Direct messages. A message goes into this phone's history first (shown
/// with a clock), then to Firestore, which keeps it on the phone and
/// uploads it when back online. Writes are therefore not awaited for the
/// server, only for local errors. Every message write stamps updatedAt, so
/// the other phone fetches only what changed ([ChatSync]).
class ChatService {
  final FirebaseFirestore _db;

  /// This account's history; null when signed out.
  final ChatStore? _store;
  ChatService({FirebaseFirestore? db, ChatStore? store})
    : _db = db ?? FirebaseFirestore.instance,
      _store = store;

  static const _uuid = Uuid();

  CollectionReference<Map<String, dynamic>> get _chats =>
      _db.collection(chatsCollection);

  CollectionReference<Map<String, dynamic>> _messages(String chatId) =>
      _chats.doc(chatId).collection(messagesCollection);

  /// Runs a change to the history; it never stops the Firestore write.
  Future<void> _local(Future<void> Function(ChatStore store) change) async {
    final store = _store;
    if (store == null) return;
    try {
      await change(store);
    } catch (e) {
      dev.log('Chat history not updated: $e', name: 'ChatService');
    }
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

  /// Whether the chat [chatId] exists (asked from the server when online).
  Future<bool> chatExists(String chatId) async =>
      (await _chats.doc(chatId).get()).exists;

  Future<void> _write(Future<void> Function() write, String what) async {
    try {
      await write();
    } catch (e) {
      dev.log('Chat $what failed: $e', name: 'ChatService');
      rethrow;
    }
  }

  /// Shows the message at once, then sends it without waiting for the
  /// server; [onError] hears if it's refused (it's then marked failed).
  void _send(
    String chatId,
    Map<String, dynamic> doc, {
    void Function(Object error)? onError,
  }) {
    final id = doc['id'] as String;
    unawaited(
      _local((s) => s.addPending(chatId, doc)).then((_) async {
        try {
          await _messages(chatId).doc(id).set(doc);
          await _local((s) => s.setStatus(chatId, id, ChatSendStatus.sent));
          await _confirm(chatId, id);
        } catch (e) {
          dev.log('Chat send failed: $e', name: 'ChatService');
          await _local((s) => s.setStatus(chatId, id, ChatSendStatus.failed));
          onError?.call(e);
        }
      }),
    );
  }

  /// The server took message [id]: its reply put the server's copy (with
  /// its server time, which the ticks go by) in Firestore's cache. Keeps
  /// that copy, without a read; a later fetch fills in any it misses.
  Future<void> _confirm(String chatId, String id) async {
    try {
      final snap = await _messages(
        chatId,
      ).doc(id).get(const GetOptions(source: Source.cache));
      final data = snap.data();
      if (data == null ||
          snap.metadata.hasPendingWrites ||
          data['createdAt'] is! Timestamp) {
        return;
      }
      await _local((s) => s.ingest(chatId, [(id: id, data: data)]));
    } catch (e) {
      dev.log('Sent message not confirmed: $e', name: 'ChatService');
    }
  }

  void sendText({
    required ChatThread chat,
    required String me,
    required String text,
    ReplyRef? replyTo,
    void Function(Object error)? onError,

    /// The message's id, when it was chosen elsewhere (a notification reply).
    String? id,
  }) {
    _send(
      chat.id,
      ChatMessage.newDoc(
        id: id ?? _uuid.v4(),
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

  /// A photo already uploaded to chats/{chatId}/{id}; [text] is its
  /// caption. Sent like any message (works offline from here on).
  void sendImage({
    required String chatId,
    required String id,
    required String me,
    required ChatImage image,
    required int retentionDays,
    String text = '',
    String? album,
    ReplyRef? replyTo,
    void Function(Object error)? onError,
  }) {
    _send(
      chatId,
      ChatMessage.newDoc(
        id: id,
        senderId: me,
        type: ChatMessageType.image,
        image: image,
        album: album,
        text: text,
        replyTo: replyTo,
        retentionDays: retentionDays,
        now: DateTime.now(),
      ),
      onError: onError,
    );
  }

  /// A voice note already uploaded to chats/{chatId}/{id}.
  void sendVoice({
    required String chatId,
    required String id,
    required String me,
    required ChatVoice voice,
    required int retentionDays,
    ReplyRef? replyTo,
    void Function(Object error)? onError,
  }) {
    _send(
      chatId,
      ChatMessage.newDoc(
        id: id,
        senderId: me,
        type: ChatMessageType.voice,
        voice: voice,
        replyTo: replyTo,
        retentionDays: retentionDays,
        now: DateTime.now(),
      ),
      onError: onError,
    );
  }

  void sendVideo({
    required String chatId,
    required String id,
    required String me,
    required ChatVideo video,
    required int retentionDays,
    String text = '',
    ReplyRef? replyTo,
    void Function(Object error)? onError,
  }) {
    _send(
      chatId,
      ChatMessage.newDoc(
        id: id,
        senderId: me,
        type: ChatMessageType.video,
        video: video,
        text: text,
        replyTo: replyTo,
        retentionDays: retentionDays,
        now: DateTime.now(),
      ),
      onError: onError,
    );
  }

  void sendFile({
    required String chatId,
    required String id,
    required String me,
    required ChatFile file,
    required int retentionDays,
    ReplyRef? replyTo,
    void Function(Object error)? onError,
  }) {
    _send(
      chatId,
      ChatMessage.newDoc(
        id: id,
        senderId: me,
        type: ChatMessageType.file,
        file: file,
        replyTo: replyTo,
        retentionDays: retentionDays,
        now: DateTime.now(),
      ),
      onError: onError,
    );
  }

  /// I played the other person's voice note: their mic turns blue.
  void markPlayed(String chatId, String messageId) {
    final now = DateTime.now();
    unawaited(_local((s) => s.patch(chatId, messageId, {'playedAt': now})));
    _messages(chatId)
        .doc(messageId)
        .update({
          'playedAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        })
        .catchError((_) {});
  }

  /// Shown edited here at once; the server's copy follows.
  Future<void> editMessage(String chatId, String messageId, String text) async {
    await _local(
      (s) => s.patch(chatId, messageId, {
        'text': text,
        'editedAt': DateTime.now(),
      }),
    );
    await _write(
      () => _messages(chatId).doc(messageId).update({
        'text': text,
        'editedAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      }),
      'edit',
    );
  }

  /// Blanks the message for both people (shown as "Message deleted"),
  /// within [chatDeleteWindow] of sending. The server then deletes its
  /// photo, if it had one.
  Future<void> deleteForEveryone(String chatId, String messageId) async {
    await _write(
      () => _messages(chatId).doc(messageId).update({
        'deletedAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
        'text': '',
        'product': FieldValue.delete(),
        'image': FieldValue.delete(),
        'voice': FieldValue.delete(),
        'video': FieldValue.delete(),
        'file': FieldValue.delete(),
        'replyTo': FieldValue.delete(),
        'editedAt': FieldValue.delete(),
      }),
      'delete',
    );
    await _local(
      (s) => s.patch(chatId, messageId, {
        'deletedAt': DateTime.now(),
        'text': '',
        'product': null,
        'image': null,
        'voice': null,
        'video': null,
        'file': null,
        'replyTo': null,
        'editedAt': null,
      }),
    );
  }

  /// Hides messages on this phone only.
  Future<void> deleteForMe(String chatId, Iterable<String> messageIds) =>
      _store?.hide(chatId, messageIds) ?? Future.value();

  /// Empties the chat on this phone only (the other person keeps theirs).
  Future<void> clearChat(String chatId) =>
      _store?.clear(chatId) ?? Future.value();

  /// Removes an archived chat and its history from this phone.
  Future<void> deleteFromPhone(String chatId) =>
      _store?.deleteChat(chatId) ?? Future.value();

  /// Removes from this phone a message of mine the server refused.
  Future<void> forgetFailed(String chatId, String messageId) =>
      _store?.deleteMessage(chatId, messageId) ?? Future.value();

  /// Marks the chat read up to now for [me] (the other person sees it);
  /// its notification goes.
  Future<void> markRead(String chatId, String me) async {
    unawaited(ChatNotifications.clear(chatId));
    await _write(
      () => _chats.doc(chatId).update({
        'readAt.$me': FieldValue.serverTimestamp(),
        'unread.$me': 0,
      }),
      'read',
    );
  }

  /// Changes how long messages are kept for both people, with a note in
  /// the chat. Applies to messages sent from now on.
  Future<void> setRetention(ChatThread chat, String me, int days) async {
    final batch = _db.batch();
    batch.update(_chats.doc(chat.id), {'retentionDays': days});
    final id = _uuid.v4();
    final note = ChatMessage.newDoc(
      id: id,
      senderId: me,
      type: ChatMessageType.system,
      event: ChatEvent.retention,
      days: days,
      retentionDays: days,
      now: DateTime.now(),
    );
    batch.set(_messages(chat.id).doc(id), note);
    await _local((s) => s.addPending(chat.id, note));
    try {
      await _write(batch.commit, 'retention');
    } catch (_) {
      await _local((s) => s.deleteMessage(chat.id, id));
      rethrow;
    }
    await _local((s) => s.setStatus(chat.id, id, ChatSendStatus.sent));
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

  /// Blocks (or unblocks) the other person in this chat, on all of [me]'s
  /// devices.
  Future<void> setBlocked(String chatId, String me, bool blocked) => _write(
    () => _chats.doc(chatId).update({
      'blockedBy': blocked
          ? FieldValue.arrayUnion([me])
          : FieldValue.arrayRemove([me]),
    }),
    'block',
  );
}
