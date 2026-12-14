import 'package:cloud_firestore/cloud_firestore.dart';

/// How long messages are kept, in days. Either person can pick; 30 is the
/// default and the most.
const chatRetentionOptions = [1, 7, 30];
const defaultChatRetentionDays = 30;

/// How long after sending a message can still be edited.
const chatEditWindow = Duration(hours: 1);

/// "0:07", "1:12": a voice note's length or position.
String voiceClock(int ms) {
  final secs = (ms / 1000).round().clamp(0, 99 * 60);
  return '${secs ~/ 60}:${(secs % 60).toString().padLeft(2, '0')}';
}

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
  static const image = 'image';
  static const voice = 'voice';
  static const video = 'video';
  static const file = 'file';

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

  factory ChatMessage.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final map = doc.data() ?? const {};
    final product = map['product'];
    final image = map['image'];
    final voice = map['voice'];
    final video = map['video'];
    final file = map['file'];
    final reply = map['replyTo'];
    return ChatMessage(
      id: doc.id,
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
/// base64 JPEG of its first frame shown until it plays. Videos stream when
/// played, so they aren't kept on the phone.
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
