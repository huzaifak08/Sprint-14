import 'dart:async';
import 'dart:developer' as dev;
import 'dart:io';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:digital_munshi/cache/chat/chat_store.dart';
import 'package:digital_munshi/models/chat_model.dart';

/// What a chat message carries besides text.
enum ChatMediaKind { photo, voice, video, document }

/// One message's photo, voice note, video or document, and where it is
/// kept on the server and on this phone.
@immutable
class ChatMediaRef {
  final String chatId;
  final String messageId;
  final ChatMediaKind kind;

  /// Where it is in the bucket (chats/{chatId}/{messageId}).
  final String path;

  /// Its file name on this phone.
  final String name;

  /// When the server lets it go (null: not known).
  final DateTime? expireAt;

  const ChatMediaRef({
    required this.chatId,
    required this.messageId,
    required this.kind,
    required this.path,
    required this.name,
    this.expireAt,
  });

  /// [m]'s media, or null if it has none (or was deleted).
  static ChatMediaRef? of(String chatId, ChatMessage m) {
    if (m.isDeleted) return null;
    ChatMediaRef make(ChatMediaKind kind, String path, String name) =>
        ChatMediaRef(
          chatId: chatId,
          messageId: m.id,
          kind: kind,
          path: path,
          name: name,
          expireAt: m.expireAt,
        );
    if (m.image case final i?) {
      return make(ChatMediaKind.photo, i.path, photoName);
    }
    if (m.voice case final v?) {
      return make(ChatMediaKind.voice, v.path, voiceName);
    }
    if (m.video case final v?) {
      return make(ChatMediaKind.video, v.path, videoName);
    }
    if (m.file case final f?) {
      return make(ChatMediaKind.document, f.path, safeName(f.name));
    }
    return null;
  }

  static const photoName = 'photo.jpg';
  static const voiceName = 'voice.m4a';
  static const videoName = 'video.mp4';

  /// A name safe to use as a file name (keeps the ending, so the phone
  /// knows which app opens it).
  static String safeName(String name) {
    final cleaned = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_');
    return cleaned.isEmpty || cleaned == '.' || cleaned == '..'
        ? 'document'
        : cleaned;
  }

  /// Past the time the server keeps it.
  bool expiredAt(DateTime now) => expireAt != null && !now.isBefore(expireAt!);
}

/// Where one message's media stands on this phone.
@immutable
class ChatMediaState {
  /// On the phone.
  final File? file;

  /// Downloading: 0-1 (null otherwise).
  final double? progress;

  /// Not on the phone and no longer on the server.
  final bool gone;

  const ChatMediaState({this.file, this.progress, this.gone = false});

  static const missing = ChatMediaState();

  bool get isReady => file != null;
  bool get isDownloading => progress != null;

  @override
  bool operator ==(Object other) =>
      other is ChatMediaState &&
      other.file?.path == file?.path &&
      other.progress == progress &&
      other.gone == gone;

  @override
  int get hashCode => Object.hash(file?.path, progress, gone);
}

/// The media couldn't be downloaded because the server no longer has it.
class ChatMediaGone implements Exception {
  const ChatMediaGone();
}

/// Downloads [path] from the bucket into [target], reporting 0-1.
typedef ChatMediaFetcher =
    Future<void> Function(
      String path,
      File target,
      void Function(double progress) onProgress,
      void Function(void Function() cancel) onStart,
    );

/// When media downloads by itself.
enum AutoDownload {
  never('Never'),
  wifi('Wi-Fi only'),
  always('Wi-Fi and mobile data');

  final String label;
  const AutoDownload(this.label);
}

/// The phone's auto-download choices, per kind of media.
class ChatAutoDownloadSettings {
  ChatAutoDownloadSettings._();
  static final instance = ChatAutoDownloadSettings._();

  static const defaults = {
    ChatMediaKind.photo: AutoDownload.always,
    ChatMediaKind.voice: AutoDownload.always,
    ChatMediaKind.video: AutoDownload.wifi,
    ChatMediaKind.document: AutoDownload.wifi,
  };

  final value = ValueNotifier<Map<ChatMediaKind, AutoDownload>>(defaults);
  Future<void>? _loaded;

  static String _key(ChatMediaKind k) => 'chat_auto_download_${k.name}';

  Future<void> load() => _loaded ??= _load();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      value.value = {
        for (final k in ChatMediaKind.values)
          k:
              AutoDownload.values.asNameMap()[prefs.getString(_key(k))] ??
              defaults[k]!,
      };
    } catch (_) {}
  }

  Future<void> set(ChatMediaKind kind, AutoDownload choice) async {
    value.value = {...value.value, kind: choice};
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key(kind), choice.name);
    } catch (_) {}
  }
}

/// This account's chat photos, voice notes, videos and documents on this
/// phone, kept for good (not in the cache folder) under
/// `chat_media/<uid>/<chatId>/<messageId>/<name>`, until their message is
/// deleted, the chat is cleared or the space is freed.
class ChatMedia {
  ChatMedia({ChatMediaFetcher? fetcher, Future<Directory> Function()? base})
    : _fetcher = fetcher ?? _fetchFromStorage,
      _base = base ?? getApplicationSupportDirectory;

  /// The app's one copy.
  static final instance = ChatMedia();

  final ChatMediaFetcher _fetcher;
  final Future<Directory> Function() _base;

  String? _uid;
  Directory? _root;
  Future<void>? _ready;

  /// What's on the phone: message id â†’ file, and its chat.
  final _files = <String, File>{};
  final _chatOf = <String, String>{};

  final _states = <String, ValueNotifier<ChatMediaState>>{};
  final _inflight = <String, Future<File>>{};
  final _cancels = <String, void Function()>{};

  /// No longer on the server (found out by trying).
  final _gone = <String>{};

  /// Bumped when files are added or removed (for the storage screen).
  final revision = ValueNotifier<int>(0);

  StreamSubscription<List<ChatArrival>>? _arrivals;
  StreamSubscription<ChatRemoval>? _removals;

  // Auto-downloads wait their turn, two at a time.
  final _queue = <ChatMediaRef>[];
  int _running = 0;
  static const _parallel = 2;

  Future<List<ConnectivityResult>>? _links;
  DateTime _linksAt = DateTime(2000);
  static const _linksFor = Duration(seconds: 5);

  /// [uid]'s media folder (it may not exist yet).
  static Future<Directory> rootFor(
    String uid, [
    Future<Directory> Function() base = getApplicationSupportDirectory,
  ]) async => Directory('${(await base()).path}/chat_media/$uid');

  /// Deletes [uid]'s chat media from this phone (account deleted).
  static Future<void> deleteFor(String uid) async {
    if (instance._uid == uid) instance.unbind();
    try {
      final dir = await rootFor(uid);
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (e) {
      dev.log('Chat media not deleted: $e', name: 'ChatMedia');
    }
  }

  /// Starts serving [uid]'s media (signed in), and follows [store]: new
  /// messages download as the settings say, removed ones lose their files.
  Future<void> bind(String uid, {ChatStore? store}) {
    if (_uid != uid) {
      unbind();
      _uid = uid;
      _ready = _scan(uid);
    }
    if (store != null) {
      _arrivals?.cancel();
      _removals?.cancel();
      _arrivals = store.arrivals.listen(_onArrivals);
      _removals = store.removals.listen(_onRemoval);
    }
    return _ready!;
  }

  /// Signed out: the files stay for the next sign-in.
  void unbind() {
    _arrivals?.cancel();
    _removals?.cancel();
    _arrivals = null;
    _removals = null;
    for (final c in _cancels.values) {
      c();
    }
    _cancels.clear();
    _inflight.clear();
    _queue.clear();
    _files.clear();
    _chatOf.clear();
    _gone.clear();
    for (final s in _states.values) {
      s.value = ChatMediaState.missing;
    }
    _states.clear();
    _uid = null;
    _root = null;
    _ready = null;
    revision.value++;
  }

  /// Waits until the files on the phone are known.
  Future<void> get ready => _ready ?? Future.value();

  Future<void> _scan(String uid) async {
    try {
      final root = await rootFor(uid, _base);
      if (_uid != uid) return;
      _root = root;
      if (!await root.exists()) return;
      await for (final chat in root.list()) {
        if (chat is! Directory) continue;
        final chatId = _last(chat.path);
        await for (final msg in chat.list()) {
          if (msg is! Directory) continue;
          final id = _last(msg.path);
          await for (final f in msg.list()) {
            if (f is! File) continue;
            if (f.path.endsWith('.part')) {
              await f.delete().catchError((_) => f);
              continue;
            }
            if (_uid != uid) return;
            _files[id] = f;
            _chatOf[id] = chatId;
            _states[id]?.value = ChatMediaState(file: f);
          }
        }
      }
      revision.value++;
    } catch (e) {
      dev.log('Chat media not scanned: $e', name: 'ChatMedia');
    }
  }

  static String _last(String path) =>
      path.split(RegExp(r'[\\/]')).where((s) => s.isNotEmpty).last;

  Future<Directory> _dirFor(String chatId, String messageId) async {
    await ready;
    final root = _root;
    if (root == null) throw StateError('Not signed in');
    return Directory('${root.path}/$chatId/$messageId');
  }

  /// The file of [messageId] if it's on the phone.
  File? fileOf(String messageId) => _files[messageId];

  ChatMediaState _stateFor(ChatMediaRef ref) {
    final file = _files[ref.messageId];
    if (file != null) return ChatMediaState(file: file);
    if (_gone.contains(ref.messageId) || ref.expiredAt(DateTime.now())) {
      return const ChatMediaState(gone: true);
    }
    return ChatMediaState.missing;
  }

  /// [ref]'s state, kept current.
  ValueListenable<ChatMediaState> stateOf(ChatMediaRef ref) {
    final n = _states.putIfAbsent(
      ref.messageId,
      () => ValueNotifier(_stateFor(ref)),
    );
    if (!n.value.isReady && !n.value.isDownloading) n.value = _stateFor(ref);
    return n;
  }

  void _set(String messageId, ChatMediaState s) {
    _states[messageId]?.value = s;
  }

  void _added(String chatId, String messageId, File f) {
    _files[messageId] = f;
    _chatOf[messageId] = chatId;
    _gone.remove(messageId);
    _set(messageId, ChatMediaState(file: f));
    revision.value++;
  }

  /// [uid]'s media file [f], put in place by a restore.
  void adopt(String uid, String chatId, String messageId, File f) {
    if (_uid == uid) _added(chatId, messageId, f);
  }

  /// Keeps my sent copy of a message's media ([bytes], or a copy of the
  /// file at [from]), so it's never downloaded again.
  Future<File?> keep({
    required String chatId,
    required String messageId,
    required String name,
    Uint8List? bytes,
    String? from,
  }) async {
    try {
      final dir = await _dirFor(chatId, messageId);
      await dir.create(recursive: true);
      final target = File('${dir.path}/${ChatMediaRef.safeName(name)}');
      if (bytes != null) {
        await target.writeAsBytes(bytes, flush: true);
      } else if (from != null) {
        await File(from).copy(target.path);
      } else {
        return null;
      }
      _added(chatId, messageId, target);
      return target;
    } catch (e) {
      dev.log('Sent media not kept: $e', name: 'ChatMedia');
      return null;
    }
  }

  /// Downloads [ref] if it isn't on the phone yet. Throws [ChatMediaGone]
  /// when the server no longer has it.
  Future<File> fetch(ChatMediaRef ref) {
    final have = _files[ref.messageId];
    if (have != null) return Future.value(have);
    return _inflight[ref.messageId] ??= _download(ref).whenComplete(() {
      // A block: returning the removed future would wait on itself.
      _inflight.remove(ref.messageId);
    });
  }

  Future<File> _download(ChatMediaRef ref) async {
    final id = ref.messageId;
    final uid = _uid;
    if (_gone.contains(id) || ref.expiredAt(DateTime.now())) {
      _set(id, const ChatMediaState(gone: true));
      throw const ChatMediaGone();
    }
    final dir = await _dirFor(ref.chatId, id);
    final target = File('${dir.path}/${ref.name}');
    final part = File('${target.path}.part');
    _set(id, const ChatMediaState(progress: 0));
    try {
      await dir.create(recursive: true);
      await _fetcher(
        ref.path,
        part,
        (p) => _set(id, ChatMediaState(progress: p.clamp(0.0, 1.0))),
        (cancel) => _cancels[id] = cancel,
      );
      if (_uid != uid) throw StateError('Signed out');
      final file = await part.rename(target.path);
      _added(ref.chatId, id, file);
      return file;
    } catch (e) {
      part.delete().catchError((_) => part);
      if (e is FirebaseException &&
          (e.code == 'object-not-found' || e.code == 'unauthorized')) {
        _gone.add(id);
        _set(id, const ChatMediaState(gone: true));
        throw const ChatMediaGone();
      }
      dev.log('Chat media not downloaded: $e', name: 'ChatMedia');
      _set(id, ChatMediaState.missing);
      rethrow;
    } finally {
      _cancels.remove(id);
    }
  }

  /// Stops downloading [messageId].
  void cancel(String messageId) {
    _queue.removeWhere((r) => r.messageId == messageId);
    _cancels[messageId]?.call();
  }

  static bool isCancel(Object e) =>
      e is FirebaseException && e.code == 'canceled';

  /// Downloads [ref] now if the settings allow it on this connection.
  Future<void> autoFetch(ChatMediaRef ref) async {
    if (_files.containsKey(ref.messageId) ||
        _inflight.containsKey(ref.messageId) ||
        _queue.any((r) => r.messageId == ref.messageId) ||
        _gone.contains(ref.messageId) ||
        ref.expiredAt(DateTime.now())) {
      return;
    }
    if (!await _allowed(ref.kind)) return;
    if (_files.containsKey(ref.messageId) ||
        _queue.any((r) => r.messageId == ref.messageId)) {
      return;
    }
    _queue.add(ref);
    _pump();
  }

  Future<bool> _allowed(ChatMediaKind kind) async {
    final settings = ChatAutoDownloadSettings.instance;
    await settings.load();
    final choice = settings.value.value[kind]!;
    if (choice == AutoDownload.never) return false;
    try {
      // Asked once every few seconds, not once per bubble scrolled past.
      final now = DateTime.now();
      if (_links == null || now.difference(_linksAt) > _linksFor) {
        _links = Connectivity().checkConnectivity();
        _linksAt = now;
      }
      final links = await _links!;
      final wifi =
          links.contains(ConnectivityResult.wifi) ||
          links.contains(ConnectivityResult.ethernet);
      if (wifi) return true;
      final mobile = links.any(
        (l) =>
            l != ConnectivityResult.none && l != ConnectivityResult.bluetooth,
      );
      return mobile && choice == AutoDownload.always;
    } catch (_) {
      return false;
    }
  }

  void _pump() {
    while (_running < _parallel && _queue.isNotEmpty) {
      final ref = _queue.removeAt(0);
      _running++;
      fetch(ref).then((_) {}, onError: (_) {}).whenComplete(() {
        _running--;
        _pump();
      });
    }
  }

  void _onArrivals(List<ChatArrival> arrivals) {
    for (final a in arrivals) {
      final ref = ChatMediaRef.of(a.chatId, a.message);
      if (ref != null) unawaited(autoFetch(ref));
    }
  }

  void _onRemoval(ChatRemoval r) {
    final ids = r.ids;
    if (ids == null) {
      unawaited(removeChat(r.chatId));
    } else {
      unawaited(remove(r.chatId, ids));
    }
  }

  /// Deletes the media of [ids] in [chatId] from this phone.
  Future<void> remove(String chatId, Iterable<String> ids) async {
    final root = _root;
    var changed = false;
    for (final id in ids) {
      cancel(id);
      final had = _files.remove(id) != null;
      _chatOf.remove(id);
      _set(id, ChatMediaState.missing);
      if (root == null) continue;
      try {
        final dir = Directory('${root.path}/$chatId/$id');
        if (await dir.exists()) {
          await dir.delete(recursive: true);
          changed = true;
        }
      } catch (_) {}
      changed |= had;
    }
    if (changed) revision.value++;
  }

  /// Deletes all of [chatId]'s media from this phone (the messages stay).
  Future<void> removeChat(String chatId) async {
    final ids = [
      for (final e in _chatOf.entries)
        if (e.value == chatId) e.key,
    ];
    for (final id in ids) {
      cancel(id);
      _files.remove(id);
      _chatOf.remove(id);
      _set(id, ChatMediaState.missing);
    }
    final root = _root;
    if (root != null) {
      try {
        final dir = Directory('${root.path}/$chatId');
        if (await dir.exists()) await dir.delete(recursive: true);
      } catch (e) {
        dev.log('Chat media not removed: $e', name: 'ChatMedia');
      }
    }
    revision.value++;
  }

  /// Bytes used on this phone, per chat id.
  Future<Map<String, int>> usage() async {
    await ready;
    final out = <String, int>{};
    for (final e in Map.of(_files).entries) {
      final chatId = _chatOf[e.key];
      if (chatId == null) continue;
      try {
        out[chatId] = (out[chatId] ?? 0) + await e.value.length();
      } catch (_) {}
    }
    return out;
  }

  static Future<void> _fetchFromStorage(
    String path,
    File target,
    void Function(double progress) onProgress,
    void Function(void Function() cancel) onStart,
  ) async {
    final task = FirebaseStorage.instance.ref(path).writeToFile(target);
    onStart(() => task.cancel().catchError((_) => false));
    final sub = task.snapshotEvents.listen((s) {
      if (s.totalBytes > 0) onProgress(s.bytesTransferred / s.totalBytes);
    }, onError: (_) {});
    try {
      await task;
    } finally {
      await sub.cancel();
    }
  }
}
