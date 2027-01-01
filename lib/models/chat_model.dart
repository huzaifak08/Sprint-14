import 'package:cloud_firestore/cloud_firestore.dart';

/// Disappearing messages, in days: 0 is Off (the default: messages stay in
/// the phones' history for good), or after 24 hours, 7 or 30 days. Either
/// person can pick.
const chatRetentionOptions = [0, 1, 7, 30];
const defaultChatRetentionDays = 0;

/// The most the server holds a message for delivery, whatever the setting.
const chatServerDays = 30;

/// How long after sending a message can still be edited.
const chatEditWindow = Duration(hours: 1);

/// How long after sending a message can still be deleted for everyone.
const chatDeleteWindow = Duration(days: 2);

/// "0:07", "1:12": a voice note's length or position.
String voiceClock(int ms) {
  final secs = (ms / 1000).round().clamp(0, 99 * 60);
  return '${secs ~/ 60}:${(secs % 60).toString().padLeft(2, '0')}';
}

/// "Off" / "24 hours" / "7 days".
String retentionLabel(int days) => switch (days) {
  <= 0 => 'Off',
  1 => '24 hours',
  _ => '$days days',
};

/// The note when someone changes disappearing messages.
String retentionEventText(String who, int days) => days <= 0
    ? '$who turned off disappearing messages'
    : '$who set messages to disappear after ${retentionLabel(days)}';

/// A time: a Firestore Timestamp, milliseconds (the phone's own chat history
/// keeps times as numbers), or already read.
DateTime? _time(Object? v) => switch (v) {
  Timestamp() => v.toDate(),
  DateTime() => v,
  int() => DateTime.fromMillisecondsSinceEpoch(v),
  _ => null,
};

/// [v] (a Firestore document or part of one) made storable as JSON: times
/// become milliseconds, and values still waiting for the server (a pending
/// server time) are left out.
Object? chatJson(Object? v) => switch (v) {
  Timestamp() => v.millisecondsSinceEpoch,
  DateTime() => v.millisecondsSinceEpoch,
  FieldValue() => null,
  Map() => {
    for (final e in v.entries)
      if (e.value is! FieldValue) '${e.key}': chatJson(e.value),
  },
  List() => [for (final x in v) chatJson(x)],
  _ => v,
};

/// Milliseconds of a time from [_time]'s inputs (null when not a time).
int? chatMillis(Object? v) => _time(v)?.millisecondsSinceEpoch;

/// A direct-message chat between two people: chats/{uidA_uidB}.
class ChatThread {
  final String id;
  final List<String> members;

  /// A business both belong to (the one it was started from, or another
  /// they still share).
  final String businessId;

  /// Disappearing messages: 0 (Off), or 1, 7 or 30 days.
  final int retentionDays;

  /// The latest message this phone shows (from its own history).
  final ChatPreview? lastMessage;
  final DateTime? lastMessageAt;
  final DateTime? createdAt;
  final Map<String, DateTime> readAt;

  /// "Delivered up to": the newest message each person's phone received
  /// (server time). Two grey ticks.
  final Map<String, DateTime> deliveredAt;
  final Map<String, int> unread;
  final List<String> mutedBy;

  /// Who of the two has blocked the other. The server then takes no new
  /// messages or calls from either.
  final List<String> blockedBy;

  /// When each person last sent a "typing" stamp (removed when they stop).
  final Map<String, DateTime> typing;

  /// When a message in it last changed, and how many were ever sent (kept
  /// by the server): phones fetch only what changed, and can tell when
  /// messages disappeared before reaching them.
  final DateTime? changedAt;
  final int messageCount;

  /// The two no longer share a business: the server closed the chat and
  /// this phone keeps its history, read only.
  final bool archived;

  const ChatThread({
    required this.id,
    required this.members,
    required this.businessId,
    this.retentionDays = defaultChatRetentionDays,
    this.lastMessage,
    this.lastMessageAt,
    this.createdAt,
    this.readAt = const {},
    this.deliveredAt = const {},
    this.unread = const {},
    this.mutedBy = const [],
    this.blockedBy = const [],
    this.typing = const {},
    this.changedAt,
    this.messageCount = 0,
    this.archived = false,
  });

  /// This chat with this phone's own latest message, or archived.
  ChatThread copyWith({
    ChatPreview? lastMessage,
    DateTime? lastMessageAt,
    bool clearLast = false,
    bool? archived,
  }) => ChatThread(
    id: id,
    members: members,
    businessId: businessId,
    retentionDays: retentionDays,
    lastMessage: clearLast ? null : lastMessage ?? this.lastMessage,
    lastMessageAt: clearLast ? null : lastMessageAt ?? this.lastMessageAt,
    createdAt: createdAt,
    readAt: readAt,
    deliveredAt: deliveredAt,
    unread: archived == true ? const {} : unread,
    mutedBy: mutedBy,
    blockedBy: blockedBy,
    typing: archived == true ? const {} : typing,
    changedAt: changedAt,
    messageCount: messageCount,
    archived: archived ?? this.archived,
  );

  /// One chat per pair: the two ids sorted, joined by '_'.
  static String idFor(String a, String b) {
    final pair = [a, b]..sort();
    return '${pair[0]}_${pair[1]}';
  }

  String otherId(String me) =>
      members.firstWhere((m) => m != me, orElse: () => me);

  int unreadFor(String me) => unread[me] ?? 0;

  bool isMutedFor(String me) => mutedBy.contains(me);

  bool isBlockedBy(String uid) => blockedBy.contains(uid);

  bool get isBlocked => blockedBy.isNotEmpty;

  /// Whether messages can be sent in it.
  bool get isOpen => !archived && !isBlocked;

  /// When the other person last read this chat.
  DateTime? seenBy(String uid) => readAt[uid];

  /// Last activity, for sorting the chat list.
  DateTime get activityAt =>
      lastMessageAt ?? createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);

  /// The ticks on my message [m], WhatsApp style, from what [other]'s
  /// phone has received and read.
  ChatTick tickOf(ChatMessage m, String other) {
    if (m.status == ChatSendStatus.failed) return ChatTick.failed;
    if (m.status == ChatSendStatus.pending) return ChatTick.pending;
    final at = m.createdAt;
    if (at == null) return ChatTick.sent;
    final read = readAt[other];
    if (read != null && !at.isAfter(read)) return ChatTick.read;
    final got = deliveredAt[other];
    if (got != null && !at.isAfter(got)) return ChatTick.delivered;
    return ChatTick.sent;
  }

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
    return ChatThread(
      id: id,
      members: List<String>.from(map['members'] ?? const []),
      businessId: map['businessId'] ?? '',
      retentionDays:
          (map['retentionDays'] as num?)?.toInt() ?? defaultChatRetentionDays,
      lastMessage: last is Map
          ? ChatPreview.fromMap(Map<String, dynamic>.from(last))
          : null,
      lastMessageAt: _time(map['lastMessageAt']),
      createdAt: _time(map['createdAt']),
      readAt: read,
      deliveredAt: times(map['deliveredAt']),
      unread: unread,
      mutedBy: List<String>.from(map['mutedBy'] ?? const []),
      blockedBy: List<String>.from(map['blockedBy'] ?? const []),
      typing: times(map['typing']),
      changedAt: _time(map['changedAt']),
      messageCount: (map['messageCount'] as num?)?.toInt() ?? 0,
    );
  }
}

/// The ticks on a message I sent: clock (waiting), error (refused), one
/// grey (on the server), two grey (on their phone), two blue (read).
enum ChatTick { pending, failed, sent, delivered, read }

/// Where a message I wrote is: still on this phone, refused, or sent.
enum ChatSendStatus { pending, failed, sent }

/// The chat list's one-line summary of the latest message.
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

  /// A call entry's call (worded from each side in the chat list).
  final ChatCall? call;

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
    this.call,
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
    call: map['call'] is Map
        ? ChatCall.fromMap(Map<String, dynamic>.from(map['call'] as Map))
        : null,
  );

  /// The summary of message [m] from this phone's history.
  factory ChatPreview.of(ChatMessage m) => ChatPreview(
    id: m.id,
    type: m.type,
    text: m.snippet.replaceAll(RegExp(r'\s+'), ' ').trim(),
    senderId: m.senderId,
    deleted: m.isDeleted,
    event: m.event,
    days: m.event == ChatEvent.missed ? m.missed : m.days,
    at: m.time,
    expireAt: m.disappearsAt,
    call: m.call,
  );

  @override
  bool operator ==(Object other) =>
      other is ChatPreview &&
      other.id == id &&
      other.type == type &&
      other.text == text &&
      other.senderId == senderId &&
      other.deleted == deleted &&
      other.event == event &&
      other.days == days &&
      other.at == at &&
      other.expireAt == expireAt &&
      other.call == call;

  @override
  int get hashCode => Object.hash(
    id,
    type,
    text,
    senderId,
    deleted,
    event,
    days,
    at,
    expireAt,
    call,
  );
}

abstract final class ChatMessageType {
  static const text = 'text';
  static const product = 'product';
  static const image = 'image';
  static const voice = 'voice';
  static const video = 'video';
  static const file = 'file';

  /// A centred note, e.g. "Sara set messages to disappear after 7 days".
  static const system = 'system';

  /// A call's record, written by the server when the call ends ([ChatCall]).
  static const call = 'call';
}

/// What a system note is about.
abstract final class ChatEvent {
  static const retention = 'retention';

  /// Only on this phone: messages that disappeared before reaching it
  /// (it was offline longer than they were kept).
  static const missed = 'missed';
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

  /// A photo ([ChatMessageType.image]); [text] is its caption.
  final ChatImage? image;

  /// Photos sent together share this id; four or more show as one grid.
  final String? album;

  /// A voice note ([ChatMessageType.voice]).
  final ChatVoice? voice;

  /// When the other person first played this voice note.
  final DateTime? playedAt;

  /// A video ([ChatMessageType.video]); [text] is its caption.
  final ChatVideo? video;

  /// A document ([ChatMessageType.file]).
  final ChatFile? file;
  final ReplyRef? replyTo;

  /// Server time; null while the message is still waiting to upload.
  final DateTime? createdAt;

  /// The sender's clock when sent (shown until [createdAt] arrives).
  final DateTime sentAt;

  /// When the server lets it go (its delivery buffer, 30 days at most).
  final DateTime? expireAt;

  /// Set only on disappearing messages: when it goes from the phones too
  /// (by the sender's clock; see [disappearsAt]).
  final DateTime? disappearAt;
  final DateTime? editedAt;
  final DateTime? deletedAt;

  /// Server time of its last change (phones sync from it).
  final DateTime? updatedAt;

  /// System notes ([ChatEvent]): 'retention' with [days], or 'missed'
  /// with how many [missed].
  final String? event;
  final int? days;
  final int? missed;

  /// A call entry ([ChatMessageType.call]): the server's record of a call.
  final ChatCall? call;

  /// Mine: still on this phone, refused by the server, or sent.
  final ChatSendStatus status;

  const ChatMessage({
    required this.id,
    required this.senderId,
    required this.type,
    this.text = '',
    this.product,
    this.image,
    this.album,
    this.voice,
    this.playedAt,
    this.video,
    this.file,
    this.replyTo,
    this.createdAt,
    required this.sentAt,
    this.expireAt,
    this.disappearAt,
    this.editedAt,
    this.deletedAt,
    this.updatedAt,
    this.event,
    this.days,
    this.missed,
    this.call,
    this.status = ChatSendStatus.sent,
  });

  DateTime get time => createdAt ?? sentAt;
  bool get isDeleted => deletedAt != null;
  bool get isEdited => editedAt != null && !isDeleted;
  bool get isSystem => type == ChatMessageType.system;

  /// A call entry: no reply, edit, copy or delete for everyone.
  bool get isCall => type == ChatMessageType.call;

  /// Not yet on the server.
  bool get isPending => status == ChatSendStatus.pending;

  /// Its disappearing setting when sent: 0 (Off), or 1, 7 or 30 days (its
  /// [disappearAt] minus when it was sent, both by the sender's clock,
  /// snapped to the choices).
  int get retentionDays {
    final e = disappearAt;
    if (e == null) return 0;
    final days = e.difference(sentAt).inMinutes / (24 * 60);
    return chatRetentionOptions
        .where((d) => d > 0)
        .reduce((best, d) => (d - days).abs() < (best - days).abs() ? d : best);
  }

  /// A disappearing message. The others stay in this phone's history after
  /// the server lets them go.
  bool get disappears => disappearAt != null;

  /// When a disappearing message goes: by the server's clock once it's
  /// there (a phone's clock may be wrong), else by the sender's.
  DateTime? get disappearsAt {
    if (disappearAt == null) return null;
    final at = createdAt;
    return at == null ? disappearAt : at.add(Duration(days: retentionDays));
  }

  /// Gone from this phone: a disappearing message past its time. The
  /// server deletes it too, but that can run up to a day late.
  bool isGoneAt(DateTime now) {
    final at = disappearsAt;
    return at != null && !now.isBefore(at);
  }

  bool isMine(String me) => senderId == me;

  /// Only the sender, only text, only within [chatEditWindow].
  bool canEdit(String me, DateTime now) =>
      isMine(me) &&
      !isDeleted &&
      !isPending &&
      type == ChatMessageType.text &&
      now.difference(time) < chatEditWindow;

  /// Only the sender, only within [chatDeleteWindow] (a little less, so
  /// the server's clock still agrees).
  bool canDeleteForEveryone(String me, DateTime now) =>
      !isCall &&
      isMine(me) &&
      !isDeleted &&
      status == ChatSendStatus.sent &&
      now.difference(time) < chatDeleteWindow - const Duration(minutes: 1);

  /// Short text for reply quotes.
  String get snippet {
    if (isDeleted) return 'Message deleted';
    if (isCall) return call?.neutralLabel ?? 'Voice call';
    if (type == ChatMessageType.product) {
      return product?.title ?? 'Product';
    }
    if (type == ChatMessageType.image) {
      return text.trim().isEmpty ? 'Photo' : text;
    }
    if (type == ChatMessageType.voice) {
      return 'Voice message (${voiceClock(voice?.durationMs ?? 0)})';
    }
    if (type == ChatMessageType.video) {
      return text.trim().isEmpty ? 'Video' : text;
    }
    if (type == ChatMessageType.file) {
      return file?.name ?? 'Document';
    }
    return text;
  }

  /// A message as Firestore has it ([status] pending while it waits to
  /// upload).
  factory ChatMessage.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) =>
      ChatMessage.fromMap(
        doc.id,
        doc.data() ?? const {},
        status: doc.metadata.hasPendingWrites
            ? ChatSendStatus.pending
            : ChatSendStatus.sent,
      );

  /// A message from its document: Firestore's, or this phone's stored copy
  /// ([chatJson], times in milliseconds).
  factory ChatMessage.fromMap(
    String id,
    Map<String, dynamic> map, {
    ChatSendStatus status = ChatSendStatus.sent,
  }) {
    final product = map['product'];
    final image = map['image'];
    final voice = map['voice'];
    final video = map['video'];
    final file = map['file'];
    final reply = map['replyTo'];
    return ChatMessage(
      id: id,
      senderId: map['senderId'] ?? '',
      type: map['type'] ?? ChatMessageType.text,
      text: map['text'] ?? '',
      product: product is Map
          ? SharedProduct.fromMap(Map<String, dynamic>.from(product))
          : null,
      image: image is Map
          ? ChatImage.fromMap(Map<String, dynamic>.from(image))
          : null,
      album: map['album'] is String ? map['album'] as String : null,
      voice: voice is Map
          ? ChatVoice.fromMap(Map<String, dynamic>.from(voice))
          : null,
      playedAt: _time(map['playedAt']),
      video: video is Map
          ? ChatVideo.fromMap(Map<String, dynamic>.from(video))
          : null,
      file: file is Map
          ? ChatFile.fromMap(Map<String, dynamic>.from(file))
          : null,
      replyTo: reply is Map
          ? ReplyRef.fromMap(Map<String, dynamic>.from(reply))
          : null,
      createdAt: _time(map['createdAt']),
      sentAt: _time(map['sentAt']) ?? DateTime.now(),
      expireAt: _time(map['expireAt']),
      disappearAt: _time(map['disappearAt']),
      editedAt: _time(map['editedAt']),
      deletedAt: _time(map['deletedAt']),
      updatedAt: _time(map['updatedAt']),
      event: map['event'],
      days: (map['days'] as num?)?.toInt(),
      missed: (map['missed'] as num?)?.toInt(),
      call: map['call'] is Map
          ? ChatCall.fromMap(Map<String, dynamic>.from(map['call'] as Map))
          : null,
      status: status,
    );
  }

  /// The document for a new message. [now] is this phone's clock;
  /// [retentionDays] the chat's disappearing setting (0: Off, held on the
  /// server for [chatServerDays] only).
  static Map<String, dynamic> newDoc({
    required String id,
    required String senderId,
    required String type,
    required int retentionDays,
    required DateTime now,
    String text = '',
    SharedProduct? product,
    ChatImage? image,
    String? album,
    ChatVoice? voice,
    ChatVideo? video,
    ChatFile? file,
    ReplyRef? replyTo,
    String? event,
    int? days,
  }) => {
    'id': id,
    'senderId': senderId,
    'type': type,
    'text': text,
    'product': ?product?.toMap(),
    'image': ?image?.toMap(),
    'album': ?album,
    'voice': ?voice?.toMap(),
    'video': ?video?.toMap(),
    'file': ?file?.toMap(),
    'replyTo': ?replyTo?.toMap(),
    'event': ?event,
    'days': ?days,
    'createdAt': FieldValue.serverTimestamp(),
    'updatedAt': FieldValue.serverTimestamp(),
    'sentAt': Timestamp.fromDate(now),
    'expireAt': Timestamp.fromDate(
      now.add(
        Duration(days: retentionDays > 0 ? retentionDays : chatServerDays),
      ),
    ),
    if (retentionDays > 0)
      'disappearAt': Timestamp.fromDate(now.add(Duration(days: retentionDays))),
  };
}

/// A call's record in the chat (calls/{callId} when it ended). The caller
/// is the message's sender; each side words it from its own view.
class ChatCall {
  final String callId;
  final String callType;

  /// completed, missed, cancelled, busy, declined or failed.
  final String outcome;
  final int durationMs;

  /// When the call started (server time).
  final DateTime? startedAt;

  const ChatCall({
    required this.callId,
    this.callType = 'audio',
    required this.outcome,
    this.durationMs = 0,
    this.startedAt,
  });

  factory ChatCall.fromMap(Map<String, dynamic> map) => ChatCall(
    callId: map['callId'] as String? ?? '',
    callType: map['callType'] as String? ?? 'audio',
    outcome: map['outcome'] as String? ?? 'failed',
    durationMs: (map['durationMs'] as num?)?.toInt() ?? 0,
    startedAt: _time(map['startedAt']),
  );

  bool get completed => outcome == 'completed';

  /// The other person never got to talk: a missed call for the callee.
  bool get missedForCallee =>
      outcome == 'missed' || outcome == 'cancelled' || outcome == 'busy';

  Duration get duration => Duration(milliseconds: durationMs);

  /// "3:12" or "1:02:05".
  static String clock(Duration d) {
    final s = d.inSeconds;
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    final ss = (s % 60).toString().padLeft(2, '0');
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
  }

  /// From [mine] (I called) or the other side: "Outgoing call · 3:12",
  /// "No answer", "Declined", "Missed voice call", "Declined call", ...
  String labelFor({required bool mine}) {
    if (mine) {
      return switch (outcome) {
        'completed' => 'Outgoing call · ${clock(duration)}',
        'missed' => 'No answer',
        'busy' => 'Busy',
        'declined' => 'Declined',
        'cancelled' => 'Cancelled call',
        _ => "Call didn't connect",
      };
    }
    if (completed) return 'Incoming call · ${clock(duration)}';
    if (missedForCallee) return 'Missed voice call';
    if (outcome == 'declined') return 'Declined call';
    return 'Missed voice call';
  }

  /// A missed call, from my side: red in the chat.
  bool missedFor({required bool mine}) => !mine && !completed;

  /// Without knowing whose side (reply quotes, search).
  String get neutralLabel =>
      completed ? 'Voice call · ${clock(duration)}' : 'Voice call';

  @override
  bool operator ==(Object other) =>
      other is ChatCall &&
      other.callId == callId &&
      other.outcome == outcome &&
      other.durationMs == durationMs;

  @override
  int get hashCode => Object.hash(callId, outcome, durationMs);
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

/// A photo in a chat: the file at chats/{chatId}/{messageId} (a JPEG, at
/// most 1280 px on its shorter side), its size, and [thumb], a tiny base64
/// JPEG shown blurred while the photo loads.
class ChatImage {
  final String path;
  final String url;
  final int width;
  final int height;
  final String thumb;

  const ChatImage({
    required this.path,
    required this.url,
    required this.width,
    required this.height,
    this.thumb = '',
  });

  /// Width / height (1 if unknown).
  double get aspectRatio => width > 0 && height > 0 ? width / height : 1;

  Map<String, dynamic> toMap() => {
    'path': path,
    'url': url,
    'width': width,
    'height': height,
    'thumb': thumb,
  };

  factory ChatImage.fromMap(Map<String, dynamic> map) => ChatImage(
    path: map['path'] ?? '',
    url: map['url'] ?? '',
    width: (map['width'] as num?)?.toInt() ?? 0,
    height: (map['height'] as num?)?.toInt() ?? 0,
    thumb: map['thumb'] ?? '',
  );
}

/// A video in a chat: an MP4 at chats/{chatId}/{messageId} (shrunk to
/// about 960x540 before upload), its size and length, and [poster], a small
/// base64 JPEG of its first frame shown until it's downloaded. Kept on the
/// phone once downloaded (see ChatMedia).
class ChatVideo {
  final String path;
  final String url;
  final int width;
  final int height;
  final int durationMs;
  final String poster;

  const ChatVideo({
    required this.path,
    required this.url,
    required this.width,
    required this.height,
    required this.durationMs,
    this.poster = '',
  });

  /// Width / height (16:9 if unknown).
  double get aspectRatio => width > 0 && height > 0 ? width / height : 16 / 9;

  Map<String, dynamic> toMap() => {
    'path': path,
    'url': url,
    'width': width,
    'height': height,
    'durationMs': durationMs,
    'poster': poster,
  };

  factory ChatVideo.fromMap(Map<String, dynamic> map) => ChatVideo(
    path: map['path'] ?? '',
    url: map['url'] ?? '',
    width: (map['width'] as num?)?.toInt() ?? 0,
    height: (map['height'] as num?)?.toInt() ?? 0,
    durationMs: (map['durationMs'] as num?)?.toInt() ?? 0,
    poster: map['poster'] ?? '',
  );
}

/// A document in a chat: the file at chats/{chatId}/{messageId}, sent as
/// is, with its original [name] and [size] in bytes. It's downloaded only
/// when opened.
class ChatFile {
  final String path;
  final String url;
  final String name;
  final int size;

  const ChatFile({
    required this.path,
    required this.url,
    required this.name,
    required this.size,
  });

  /// The documents that can be sent, by extension.
  static const extensions = [
    'pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'txt', 'csv', //
    'rtf', 'odt', 'ods', 'odp', 'zip',
  ];

  /// At most this big.
  static const maxBytes = 25 * 1024 * 1024;

  /// "pdf", "docx"... ('' if none).
  String get extension {
    final dot = name.lastIndexOf('.');
    return dot < 0 || dot == name.length - 1
        ? ''
        : name.substring(dot + 1).toLowerCase();
  }

  static bool allowed(String name) {
    final dot = name.lastIndexOf('.');
    return dot >= 0 &&
        extensions.contains(name.substring(dot + 1).toLowerCase());
  }

  Map<String, dynamic> toMap() => {
    'path': path,
    'url': url,
    'name': name,
    'size': size,
  };

  factory ChatFile.fromMap(Map<String, dynamic> map) => ChatFile(
    path: map['path'] ?? '',
    url: map['url'] ?? '',
    name: map['name'] ?? '',
    size: (map['size'] as num?)?.toInt() ?? 0,
  );
}

/// "820 KB", "3.4 MB".
String fileSizeLabel(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
  final mb = bytes / (1024 * 1024);
  return '${mb < 10 ? mb.toStringAsFixed(1) : mb.round()} MB';
}

/// A voice note in a chat: an AAC recording at chats/{chatId}/{messageId},
/// its length, and a small waveform (bar heights 0-100) drawn in the bubble.
class ChatVoice {
  final String path;
  final String url;
  final int durationMs;
  final List<int> waveform;

  const ChatVoice({
    required this.path,
    required this.url,
    required this.durationMs,
    this.waveform = const [],
  });

  Duration get duration => Duration(milliseconds: durationMs);

  Map<String, dynamic> toMap() => {
    'path': path,
    'url': url,
    'durationMs': durationMs,
    'waveform': waveform,
  };

  factory ChatVoice.fromMap(Map<String, dynamic> map) => ChatVoice(
    path: map['path'] ?? '',
    url: map['url'] ?? '',
    durationMs: (map['durationMs'] as num?)?.toInt() ?? 0,
    waveform: [
      for (final v in (map['waveform'] as List? ?? const []))
        if (v is num) v.toInt().clamp(0, 100),
    ],
  );

  /// [samples] (loudness 0-1, any number) squeezed to [bars] heights 0-100,
  /// each the loudest moment of its slice, so short bursts still show.
  static List<int> waveformOf(List<double> samples, {int bars = 48}) {
    if (samples.isEmpty) return const [];
    final out = <int>[];
    for (var b = 0; b < bars; b++) {
      final from = (b * samples.length / bars).floor();
      final to = ((b + 1) * samples.length / bars).ceil().clamp(
        from + 1,
        samples.length,
      );
      var peak = 0.0;
      for (var i = from; i < to && i < samples.length; i++) {
        if (samples[i] > peak) peak = samples[i];
      }
      out.add((peak.clamp(0.0, 1.0) * 100).round());
    }
    return out;
  }
}

/// The message a reply quotes. Keeps its own copy of the text, so the quote
/// still reads after the original is deleted or disappears.
class ReplyRef {
  final String messageId;
  final String senderId;
  final String type;
  final String text;

  /// A quoted photo's tiny preview, or a quoted video's poster (base64
  /// JPEG), or ''.
  final String thumb;

  /// A quoted photo's address, for a sharp preview while it still exists
  /// ('' when not a photo).
  final String url;

  const ReplyRef({
    required this.messageId,
    required this.senderId,
    required this.type,
    required this.text,
    this.thumb = '',
    this.url = '',
  });

  factory ReplyRef.of(ChatMessage m) => ReplyRef(
    messageId: m.id,
    senderId: m.senderId,
    type: m.type,
    text: m.snippet.length > 200 ? m.snippet.substring(0, 200) : m.snippet,
    thumb: m.isDeleted ? '' : m.image?.thumb ?? m.video?.poster ?? '',
    url: m.isDeleted ? '' : m.image?.url ?? '',
  );

  Map<String, dynamic> toMap() => {
    'messageId': messageId,
    'senderId': senderId,
    'type': type,
    'text': text,
    if (thumb.isNotEmpty) 'thumb': thumb,
    if (url.isNotEmpty) 'url': url,
  };

  factory ReplyRef.fromMap(Map<String, dynamic> map) => ReplyRef(
    messageId: map['messageId'] ?? '',
    senderId: map['senderId'] ?? '',
    type: map['type'] ?? ChatMessageType.text,
    text: map['text'] ?? '',
    thumb: map['thumb'] ?? '',
    url: map['url'] ?? '',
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
