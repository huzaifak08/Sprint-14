import 'dart:async';
import 'dart:developer' as dev;
import 'dart:math' as math;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:uuid/uuid.dart';

/// Direct messages. Sending works offline: Firestore keeps the write on the
/// phone (shown with a clock) and uploads it when back online. Writes are
/// therefore not awaited for the server, only for local errors.
class ChatService {
  final FirebaseFirestore _db;
  final FirebaseFunctions? _functions;
  ChatService([FirebaseFirestore? db, FirebaseFunctions? functions])
    : _db = db ?? FirebaseFirestore.instance,
      _functions = functions;

  static const _uuid = Uuid();

  CollectionReference<Map<String, dynamic>> get _chats =>
      _db.collection(chatsCollection);

  CollectionReference<Map<String, dynamic>> _messages(String chatId) =>
      _chats.doc(chatId).collection(messagesCollection);

  /// Every chat [uid] is in, newest activity first. A chat that didn't
  /// change keeps the same object, so screens watching one chat aren't
  /// rebuilt by activity in another.
  Stream<List<ChatThread>> streamChats(String uid) {
    var known = <String, ChatThread>{};
    return _chats.where('members', arrayContains: uid).snapshots().map((snap) {
      final changed = {for (final c in snap.docChanges) c.doc.id};
      final next = <String, ChatThread>{
        for (final d in snap.docs)
          d.id: !changed.contains(d.id) && known.containsKey(d.id)
              ? known[d.id]!
              : ChatThread.fromMap(d.id, d.data()),
      };
      known = next;
      return next.values.toList()
        ..sort((a, b) => b.activityAt.compareTo(a.activityAt));
    });
  }

  /// A chat's messages, loaded a page at a time. Dispose it when done.
  ChatMessagePager pager(String chatId, {int pageSize = 40}) =>
      ChatMessagePager(_messages(chatId), pageSize: pageSize);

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
    _messages(chatId)
        .doc(messageId)
        .update({'playedAt': FieldValue.serverTimestamp()})
        .catchError((_) {});
  }

  Future<void> editMessage(String chatId, String messageId, String text) =>
      _write(
        () => _messages(chatId).doc(messageId).update({
          'text': text,
          'editedAt': FieldValue.serverTimestamp(),
        }),
        'edit',
      );

  /// Blanks the message for both people (shown as "Message deleted"). The
  /// server then deletes its photo, if it had one.
  Future<void> deleteForEveryone(String chatId, String messageId) => _write(
    () => _messages(chatId).doc(messageId).update({
      'deletedAt': FieldValue.serverTimestamp(),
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
  /// note. Done by the server (people can't delete messages themselves);
  /// needs a connection. Safe to try again if it fails.
  Future<void> clearChat(String chatId) => _write(() async {
    await (_functions ?? FirebaseFunctions.instance)
        .httpsCallable('clearChat')
        .call<Object?>({'chatId': chatId});
  }, 'clear');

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

/// A chat's messages, a page at a time, every page kept live.
///
/// Each message is read once however far back you scroll: a bigger page is
/// not a new query over everything loaded so far. The newest page is the
/// latest [pageSize] messages until older ones are first asked for; then it
/// becomes "everything from its oldest message on", so new messages never
/// push older ones out, and each older page is a fixed range below the one
/// before it.
class ChatMessagePager {
  ChatMessagePager(this._col, {this.pageSize = 40}) {
    _listenHead(_base.limit(pageSize));
  }

  final CollectionReference<Map<String, dynamic>> _col;
  final int pageSize;

  final _out = StreamController<ChatMessages>.broadcast();
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _headSub;
  QuerySnapshot<Map<String, dynamic>>? _head;
  bool _anchored = false;
  final List<_Page> _older = [];
  bool _closed = false;

  /// Every change to what's loaded.
  Stream<ChatMessages> get stream => _out.stream;

  /// What's loaded now; null until the first answer.
  ChatMessages? current;

  Query<Map<String, dynamic>> get _base =>
      _col.orderBy('createdAt', descending: true);

  bool get hasMore {
    if (!_anchored) return (_head?.docs.length ?? 0) >= pageSize;
    final last = _older.last.snap;
    return last == null || last.docs.length >= _older.last.limit;
  }

  bool get loadingMore => _older.isNotEmpty && _older.last.snap == null;

  void _listenHead(Query<Map<String, dynamic>> query) {
    _headSub?.cancel();
    _headSub = query.snapshots(includeMetadataChanges: true).listen((snap) {
      _head = snap;
      _emit();
    }, onError: _onError);
  }

  /// Loads [count] (default [pageSize]) older messages.
  void loadMore({int? count}) {
    if (_closed || loadingMore || !hasMore) return;
    final cursor = _older.isEmpty
        ? _head?.docs.lastOrNull
        : _older.last.snap?.docs.lastOrNull;
    if (cursor == null) return;
    if (!_anchored) {
      _anchored = true;
      _listenHead(_base.endAtDocument(cursor));
    }
    final page = _Page(math.max(count ?? pageSize, 1));
    _older.add(page);
    page.sub = _base
        .startAfterDocument(cursor)
        .limit(page.limit)
        .snapshots(includeMetadataChanges: true)
        .listen((snap) {
          page.snap = snap;
          _emit();
        }, onError: _onError);
    _emit();
  }

  void _onError(Object e) {
    dev.log('Chat messages failed: $e', name: 'ChatService');
    if (current == null && !_closed) {
      current = const ChatMessages([]);
      _out.add(current!);
    }
  }

  void _emit() {
    if (_closed || _head == null) return;
    // A message can sit in two pages for a moment (a page refills from
    // below when one of its messages is deleted): newest data wins.
    final byId = <String, ChatMessage>{};
    for (final page in _older) {
      for (final d in page.snap?.docs ?? const []) {
        byId[d.id] = ChatMessage.fromDoc(d);
      }
    }
    for (final d in _head!.docs) {
      byId[d.id] = ChatMessage.fromDoc(d);
    }
    // Oldest first; messages still waiting for a server time go last.
    final items = byId.values.toList()
      ..sort((a, b) {
        final pending = (a.createdAt == null ? 1 : 0).compareTo(
          b.createdAt == null ? 1 : 0,
        );
        if (pending != 0) return pending;
        final t = a.time.compareTo(b.time);
        return t != 0 ? t : a.id.compareTo(b.id);
      });
    current = ChatMessages(
      items,
      fromCache: _head!.metadata.isFromCache,
      hasMore: hasMore,
      loadingMore: loadingMore,
    );
    _out.add(current!);
  }

  void dispose() {
    _closed = true;
    _headSub?.cancel();
    for (final p in _older) {
      p.sub?.cancel();
    }
    _out.close();
  }
}

class _Page {
  final int limit;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? sub;
  QuerySnapshot<Map<String, dynamic>>? snap;
  _Page(this.limit);
}
