import 'package:cloud_firestore/cloud_firestore.dart';

/// How long messages are kept, in days. Either person can pick; 30 is the
/// default and the most.
const chatRetentionOptions = [1, 7, 30];
const defaultChatRetentionDays = 30;

/// How long after sending a message can still be edited.
const chatEditWindow = Duration(hours: 1);

/// "24 hours" / "7 days".
String retentionLabel(int days) => days == 1 ? '24 hours' : '$days days';

DateTime? _time(Object? v) => v is Timestamp ? v.toDate() : null;

/// A direct-message chat between two people: chats/{uidA_uidB}.
class ChatThread {
  final String id;
  final List<String> members;

  /// A business both belong to (the one it was started from, or another
  /// they still share).
  final String businessId;
  final int retentionDays;
  final ChatPreview? lastMessage;

  /// Someone's own preview, after they hid the latest message ("delete for
  /// me"): the latest message they can still see, or null for none.
  final Map<String, ChatPreview?> previewFor;
  final DateTime? lastMessageAt;
  final DateTime? createdAt;
  final Map<String, DateTime> readAt;
  final Map<String, int> unread;
  final List<String> mutedBy;

  /// When each person last sent a "typing" stamp (removed when they stop).
  final Map<String, DateTime> typing;

  const ChatThread({
    required this.id,
    required this.members,
    required this.businessId,
    this.retentionDays = defaultChatRetentionDays,
    this.lastMessage,
    this.previewFor = const {},
    this.lastMessageAt,
    this.createdAt,
    this.readAt = const {},
    this.unread = const {},
    this.mutedBy = const [],
    this.typing = const {},
  });

  /// One chat per pair: the two ids sorted, joined by '_'.
  static String idFor(String a, String b) {
    final pair = [a, b]..sort();
    return '${pair[0]}_${pair[1]}';
  }

  String otherId(String me) =>
      members.firstWhere((m) => m != me, orElse: () => me);

  int unreadFor(String me) => unread[me] ?? 0;

  bool isMutedFor(String me) => mutedBy.contains(me);

  /// When the other person last read this chat.
  DateTime? seenBy(String uid) => readAt[uid];

  /// Last activity, for sorting the chat list.
  DateTime get activityAt =>
      lastMessageAt ?? createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);

  /// [me]'s preview: their own one if they hid the latest message.
  ChatPreview? previewOf(String me) =>
      previewFor.containsKey(me) ? previewFor[me] : lastMessage;

  /// [me]'s preview, unless that message has already disappeared. Uses the
  /// message's own expiry (set when it was sent), so changing how long
  /// messages are kept doesn't hide or bring back older ones.
  ChatPreview? visiblePreview(String me, DateTime now) {
    final p = previewOf(me);
    if (p == null) return null;
    final at = p.at ?? lastMessageAt;
    final expires =
        p.expireAt ?? at?.add(Duration(days: defaultChatRetentionDays));
    if (expires == null || !now.isBefore(expires)) return null;
    return p;
  }

  /// When [me]'s preview was sent (for the time in the chat list).
  DateTime? previewTimeFor(String me) => previewOf(me)?.at ?? lastMessageAt;

  factory ChatThread.fromMap(String id, Map<String, dynamic> map) {
    Map<String, DateTime> times(Object? raw) {
      final out = <String, DateTime>{};
      (raw as Map?)?.forEach((k, v) {
        final t = _time(v);
        if (t != null) out['$k'] = t;
      });
      return out;
    }

    final read = times(map['readAt']);
    final unread = <String, int>{};
    (map['unread'] as Map?)?.forEach((k, v) {
      if (v is num) unread['$k'] = v.toInt();
    });
    final last = map['lastMessage'];
    final own = <String, ChatPreview?>{};
    (map['previewFor'] as Map?)?.forEach((k, v) {
      if (v is! Map) return;
      // {} means they can't see any message.
      own['$k'] = v.isEmpty
          ? null
          : ChatPreview.fromMap(Map<String, dynamic>.from(v));
    });
    return ChatThread(
      id: id,
      members: List<String>.from(map['members'] ?? const []),
      businessId: map['businessId'] ?? '',
      retentionDays:
          (map['retentionDays'] as num?)?.toInt() ?? defaultChatRetentionDays,
      lastMessage: last is Map
          ? ChatPreview.fromMap(Map<String, dynamic>.from(last))
          : null,
      previewFor: own,
      lastMessageAt: _time(map['lastMessageAt']),
      createdAt: _time(map['createdAt']),
      readAt: read,
      unread: unread,
      mutedBy: List<String>.from(map['mutedBy'] ?? const []),
      typing: times(map['typing']),
    );
  }
}

/// The chat list's one-line summary of the latest message (server-written).
class ChatPreview {
  final String id;
  final String type;
  final String text;
  final String senderId;
  final bool deleted;

  /// System notes: [ChatEvent] and, for retention, the days.
  final String? event;
  final int? days;

  /// When the message was sent, and when it disappears.
  final DateTime? at;
  final DateTime? expireAt;

  const ChatPreview({
    required this.id,
    required this.type,
    required this.text,
    required this.senderId,
    this.deleted = false,
    this.event,
    this.days,
    this.at,
    this.expireAt,
  });

  factory ChatPreview.fromMap(Map<String, dynamic> map) => ChatPreview(
    id: map['id'] ?? '',
    type: map['type'] ?? 'text',
    text: map['text'] ?? '',
    senderId: map['senderId'] ?? '',
    deleted: map['deleted'] == true,
    event: map['event'],
    days: (map['days'] as num?)?.toInt(),
    at: _time(map['at']),
    expireAt: _time(map['expireAt']),
  );
}

abstract final class ChatMessageType {
  static const text = 'text';
  static const product = 'product';

  /// A centred note, e.g. "Sara set messages to disappear after 7 days".
  static const system = 'system';
}

/// What a system note is about.
abstract final class ChatEvent {
  static const retention = 'retention';
  static const cleared = 'cleared';
}

/// The loaded messages, oldest first. [fromCache]: read from this phone
/// only, so the newest messages may still be on their way. [hasMore]:
/// older messages can be loaded; [loadingMore]: they're on their way.
class ChatMessages {
  final List<ChatMessage> items;
  final bool fromCache;
  final bool hasMore;
  final bool loadingMore;
  const ChatMessages(
    this.items, {
    this.fromCache = false,
    this.hasMore = false,
    this.loadingMore = false,
  });

  static const empty = ChatMessages([], fromCache: true);
}

/// A message in chats/{id}/messages.
class ChatMessage {
  final String id;
  final String senderId;
  final String type;
  final String text;
  final SharedProduct? product;
  final ReplyRef? replyTo;

  /// Server time; null while the message is still waiting to upload.
  final DateTime? createdAt;

  /// The sender's clock when sent (shown until [createdAt] arrives).
  final DateTime sentAt;
  final DateTime? expireAt;
  final DateTime? editedAt;
  final DateTime? deletedAt;
  final List<String> hiddenFor;

  /// System notes ([ChatEvent]): 'retention' with [days], or 'cleared'.
  final String? event;
  final int? days;

  /// Written on this phone but not yet confirmed by the server.
  final bool isPending;

  const ChatMessage({
    required this.id,
    required this.senderId,
    required this.type,
    this.text = '',
    this.product,
    this.replyTo,
    this.createdAt,
    required this.sentAt,
    this.expireAt,
    this.editedAt,
    this.deletedAt,
    this.hiddenFor = const [],
    this.event,
    this.days,
    this.isPending = false,
  });

  DateTime get time => createdAt ?? sentAt;
  bool get isDeleted => deletedAt != null;
  bool get isEdited => editedAt != null && !isDeleted;
  bool get isSystem => type == ChatMessageType.system;

  /// Past its disappearing time. The server deletes it, but that can run up
  /// to a day late, so the app hides it from this moment.
  bool isExpiredAt(DateTime now) =>
      expireAt != null && !now.isBefore(expireAt!);

  bool isMine(String me) => senderId == me;

  /// Only the sender, only text, only within [chatEditWindow].
  bool canEdit(String me, DateTime now) =>
      isMine(me) &&
      !isDeleted &&
      type == ChatMessageType.text &&
      now.difference(time) < chatEditWindow;

  bool canDeleteForEveryone(String me) => isMine(me) && !isDeleted;

  /// Short text for reply quotes.
  String get snippet {
    if (isDeleted) return 'Message deleted';
    if (type == ChatMessageType.product) {
      return product?.title ?? 'Product';
    }
    return text;
  }

  factory ChatMessage.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final map = doc.data() ?? const {};
    final product = map['product'];
    final reply = map['replyTo'];
    return ChatMessage(
      id: doc.id,
      senderId: map['senderId'] ?? '',
      type: map['type'] ?? ChatMessageType.text,
      text: map['text'] ?? '',
      product: product is Map
          ? SharedProduct.fromMap(Map<String, dynamic>.from(product))
          : null,
      replyTo: reply is Map
          ? ReplyRef.fromMap(Map<String, dynamic>.from(reply))
          : null,
      createdAt: _time(map['createdAt']),
      sentAt: _time(map['sentAt']) ?? DateTime.now(),
      expireAt: _time(map['expireAt']),
      editedAt: _time(map['editedAt']),
      deletedAt: _time(map['deletedAt']),
      hiddenFor: List<String>.from(map['hiddenFor'] ?? const []),
      event: map['event'],
      days: (map['days'] as num?)?.toInt(),
      isPending: doc.metadata.hasPendingWrites,
    );
  }

  /// The document for a new message. [now] is this phone's clock.
  static Map<String, dynamic> newDoc({
    required String id,
    required String senderId,
    required String type,
    required int retentionDays,
    required DateTime now,
    String text = '',
    SharedProduct? product,
    ReplyRef? replyTo,
    String? event,
    int? days,
  }) => {
    'id': id,
    'senderId': senderId,
    'type': type,
    'text': text,
    'product': ?product?.toMap(),
    'replyTo': ?replyTo?.toMap(),
    'event': ?event,
    'days': ?days,
    'createdAt': FieldValue.serverTimestamp(),
    'sentAt': Timestamp.fromDate(now),
    'expireAt': Timestamp.fromDate(now.add(Duration(days: retentionDays))),
  };
}

/// A product shared in a chat: a copy of what the sender saw, so it still
/// shows if the reader can't open that business. Never carries cost.
class SharedProduct {
  final String productId;
  final String businessId;
  final String businessName;
  final String title;
  final double price;
  final String currency;
  final String unitType;
  final String classification;

  const SharedProduct({
    required this.productId,
    required this.businessId,
    required this.businessName,
    required this.title,
    required this.price,
    required this.currency,
    required this.unitType,
    required this.classification,
  });

  Map<String, dynamic> toMap() => {
    'productId': productId,
    'businessId': businessId,
    'businessName': businessName,
    'title': title,
    'price': price,
    'currency': currency,
    'unitType': unitType,
    'classification': classification,
  };

  factory SharedProduct.fromMap(Map<String, dynamic> map) => SharedProduct(
    productId: map['productId'] ?? '',
    businessId: map['businessId'] ?? '',
    businessName: map['businessName'] ?? '',
    title: map['title'] ?? '',
    price: (map['price'] as num?)?.toDouble() ?? 0,
    currency: map['currency'] ?? '',
    unitType: map['unitType'] ?? '',
    classification: map['classification'] ?? '',
  );
}

/// The message a reply quotes. Keeps its own copy of the text, so the quote
/// still reads after the original is deleted or disappears.
class ReplyRef {
  final String messageId;
  final String senderId;
  final String type;
  final String text;

  const ReplyRef({
    required this.messageId,
    required this.senderId,
    required this.type,
    required this.text,
  });

  factory ReplyRef.of(ChatMessage m) => ReplyRef(
    messageId: m.id,
    senderId: m.senderId,
    type: m.type,
    text: m.snippet.length > 200 ? m.snippet.substring(0, 200) : m.snippet,
  );

  Map<String, dynamic> toMap() => {
    'messageId': messageId,
    'senderId': senderId,
    'type': type,
    'text': text,
  };

  factory ReplyRef.fromMap(Map<String, dynamic> map) => ReplyRef(
    messageId: map['messageId'] ?? '',
    senderId: map['senderId'] ?? '',
    type: map['type'] ?? ChatMessageType.text,
    text: map['text'] ?? '',
  );
}

/// The messages from the other person that [me] hasn't read, oldest first,
/// for the "new messages" divider. [messages] is oldest first.
///
/// Read means: sent before [readAt] (when [me] last had the chat open), or
/// before [me]'s own latest message (replying means you've read what came
/// before). The server's unread [count] is only used for a chat never
/// opened, since it can run a moment behind the read time.
List<ChatMessage> unreadSince(
  List<ChatMessage> messages, {
  required String me,
  required DateTime? readAt,
  required int count,
}) {
  final theirs = messages.where((m) => !m.isMine(me) && !m.isSystem).toList();
  if (readAt == null) {
    if (count <= 0) return const [];
    return theirs.length > count
        ? theirs.sublist(theirs.length - count)
        : theirs;
  }
  var cutoff = readAt;
  for (final m in messages) {
    if (m.isMine(me) && !m.isSystem && m.time.isAfter(cutoff)) cutoff = m.time;
  }
  return theirs.where((m) => m.time.isAfter(cutoff)).toList();
}
