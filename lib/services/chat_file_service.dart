import 'dart:async';
import 'dart:developer' as dev;
import 'dart:io';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/services/chat_service.dart';
import 'package:digital_munshi/services/chat_video_service.dart';

/// Chat documents kept on this phone, in the app's cache folder:
/// chat_files/{messageId}/{name}. A document is downloaded only when it's
/// opened, dropped when its message goes, and the folder is kept under
/// [maxBytes] and [maxAge] (least recently opened go first).
abstract final class ChatFileStore {
  static const maxBytes = 150 * 1024 * 1024;
  static const maxAge = Duration(days: 7);

  static Future<Directory> _root() async =>
      Directory('${(await getTemporaryDirectory()).path}/chat_files');

  /// A name safe to use as a file name (keeps the ending, so the phone
  /// knows which app opens it).
  static String _safe(String name) {
    final cleaned = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_');
    return cleaned.isEmpty ? 'document' : cleaned;
  }

  static Future<File> fileFor(String messageId, String name) async =>
      File('${(await _root()).path}/$messageId/${_safe(name)}');

  /// The downloaded copy, or null.
  static Future<File?> existing(String messageId, String name) async {
    final f = await fileFor(messageId, name);
    return await f.exists() ? f : null;
  }

  /// Forgets one document (deleted, cleared or disappeared).
  static Future<void> evict(String messageId) async {
    try {
      final dir = Directory('${(await _root()).path}/$messageId');
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }

  /// Forgets every chat document (sign-out).
  static Future<void> clear() async {
    try {
      final root = await _root();
      if (await root.exists()) await root.delete(recursive: true);
    } catch (_) {}
  }

  /// Drops documents not opened for [maxAge], then the least recently
  /// opened ones until the folder is under [maxBytes].
  static Future<void> prune() async {
    try {
      final root = await _root();
      if (!await root.exists()) return;
      final now = DateTime.now();
      final kept = <({Directory dir, DateTime used, int bytes})>[];
      await for (final e in root.list()) {
        if (e is! Directory) continue;
        var bytes = 0;
        var used = DateTime(2000);
        await for (final f in e.list()) {
          if (f is! File) continue;
          final stat = await f.stat();
          bytes += stat.size;
          final at = stat.accessed.isAfter(stat.modified)
              ? stat.accessed
              : stat.modified;
          if (at.isAfter(used)) used = at;
        }
        if (now.difference(used) > maxAge) {
          await e.delete(recursive: true);
        } else {
          kept.add((dir: e, used: used, bytes: bytes));
        }
      }
      kept.sort((a, b) => a.used.compareTo(b.used));
      var total = kept.fold<int>(0, (s, k) => s + k.bytes);
      for (final k in kept) {
        if (total <= maxBytes) break;
        await k.dir.delete(recursive: true);
        total -= k.bytes;
      }
    } catch (e) {
      dev.log('Chat files not pruned: $e', name: 'ChatFileStore');
    }
  }
}

/// Downloads and opens chat documents. [progress] holds the documents on
/// their way (message id → 0-1), so every bubble can show its own.
class ChatFileOpener {
  ChatFileOpener._();
  static final instance = ChatFileOpener._();

  final progress = ValueNotifier<Map<String, double>>(const {});
  final _tasks = <String, DownloadTask>{};

  void _set(String id, double? p) {
    final next = Map.of(progress.value);
    if (p == null) {
      next.remove(id);
    } else {
      next[id] = p;
    }
    progress.value = next;
  }

  /// Opens the document, downloading it first if needed. Returns an error
  /// in words, or null.
  Future<String?> open(String messageId, ChatFile file) async {
    if (_tasks.containsKey(messageId)) return null; // already on its way
    var local = await ChatFileStore.existing(messageId, file.name);
    if (local == null) {
      final target = await ChatFileStore.fileFor(messageId, file.name);
      final part = File('${target.path}.part');
      try {
        await part.parent.create(recursive: true);
        _set(messageId, 0);
        final task = FirebaseStorage.instance.ref(file.path).writeToFile(part);
        _tasks[messageId] = task;
        final sub = task.snapshotEvents.listen((s) {
          if (s.totalBytes > 0) {
            _set(messageId, s.bytesTransferred / s.totalBytes);
          }
        }, onError: (_) {});
        try {
          await task;
        } finally {
          await sub.cancel();
        }
        local = await part.rename(target.path);
      } catch (e) {
        dev.log('Chat file not downloaded: $e', name: 'ChatFileOpener');
        part.delete().catchError((_) => part);
        final cancelled = e is FirebaseException && e.code == 'canceled';
        return cancelled ? null : "The document couldn't be downloaded.";
      } finally {
        _tasks.remove(messageId);
        _set(messageId, null);
      }
      unawaited(ChatFileStore.prune());
    }
    return _launch(local);
  }

  /// Stops a download.
  void cancel(String messageId) {
    _tasks[messageId]?.cancel().catchError((_) => false);
  }

  Future<String?> _launch(File f) async {
    try {
      final r = await OpenFilex.open(f.path);
      return switch (r.type) {
        ResultType.done => null,
        ResultType.noAppToOpen => 'No app on this phone opens this document.',
        _ => "The document couldn't be opened.",
      };
    } catch (_) {
      return "The document couldn't be opened.";
    }
  }
}

/// A document picked to send.
typedef DocumentPick = ({String path, String name, int size});

/// A document on its way: shown with its progress until its message is
/// written, or "tap to retry" if the upload failed.
class PendingFile {
  /// Also the message id, and the file name in chats/{chatId}/.
  final String id;
  final String chatId;
  final String me;
  final DocumentPick pick;
  final ReplyRef? replyTo;
  final int retentionDays;
  final DateTime sentAt;

  double progress = 0;
  bool failed = false;
  bool _uploaded = false;
  String? _url;
  UploadTask? _task;

  PendingFile({
    required this.id,
    required this.chatId,
    required this.me,
    required this.pick,
    required this.replyTo,
    required this.retentionDays,
    required this.sentAt,
  });
}

/// Uploads chat documents as they are, then sends their messages. Keeps
/// going after you leave the chat.
class ChatFileSender {
  ChatFileSender._();
  static final instance = ChatFileSender._();

  static const _uuid = Uuid();
  final _pending = <String, ValueNotifier<List<PendingFile>>>{};

  ValueNotifier<List<PendingFile>> _of(String chatId) =>
      _pending.putIfAbsent(chatId, () => ValueNotifier(const []));

  /// The documents of [chatId] still on their way, oldest first.
  ValueListenable<List<PendingFile>> pendingFor(String chatId) => _of(chatId);

  void _changed(String chatId) {
    final n = _of(chatId);
    n.value = List.of(n.value);
  }

  bool _isPending(PendingFile f) => _of(f.chatId).value.contains(f);

  void _remove(PendingFile f) {
    final n = _of(f.chatId);
    n.value = n.value.where((x) => x != f).toList();
    deleteTempCopy(f.pick.path);
  }

  /// Sends each of [picks] as its own message; [replyTo] goes on the first.
  void send({
    required ChatService service,
    required ChatThread chat,
    required String me,
    required List<DocumentPick> picks,
    ReplyRef? replyTo,
    void Function(String message)? onError,
  }) {
    var first = true;
    for (final pick in picks) {
      final f = PendingFile(
        id: _uuid.v4(),
        chatId: chat.id,
        me: me,
        pick: pick,
        replyTo: first ? replyTo : null,
        retentionDays: chat.retentionDays,
        sentAt: DateTime.now(),
      );
      first = false;
      final n = _of(chat.id);
      n.value = [...n.value, f];
      unawaited(_upload(service, f, onError));
    }
  }

  void retry(
    ChatService service,
    PendingFile f, {
    void Function(String message)? onError,
  }) {
    if (!f.failed) return;
    unawaited(_upload(service, f, onError));
  }

  /// Stops or gives up on a document (an uploaded file is swept later).
  void discard(PendingFile f) {
    f._task?.cancel().catchError((_) => false);
    _remove(f);
  }

  Future<void> _upload(
    ChatService service,
    PendingFile f,
    void Function(String message)? onError,
  ) async {
    f.failed = false;
    _changed(f.chatId);
    final ref = FirebaseStorage.instance.ref('chats/${f.chatId}/${f.id}');
    try {
      if (!f._uploaded) {
        // Plain bytes: the document is never shown in a browser.
        final task = f._task = ref.putFile(
          File(f.pick.path),
          SettableMetadata(
            contentType: 'application/octet-stream',
            cacheControl: 'private, max-age=2592000',
          ),
        );
        final sub = task.snapshotEvents.listen((s) {
          if (s.totalBytes > 0) {
            f.progress = s.bytesTransferred / s.totalBytes;
            _changed(f.chatId);
          }
        }, onError: (_) {});
        try {
          await task;
        } finally {
          await sub.cancel();
          f._task = null;
        }
        f._uploaded = true;
      }
      final url = f._url ??= await ref.getDownloadURL();
      if (!_isPending(f)) return; // cancelled
      // My own copy opens without downloading it again.
      try {
        final local = await ChatFileStore.fileFor(f.id, f.pick.name);
        await local.parent.create(recursive: true);
        await File(f.pick.path).copy(local.path);
      } catch (_) {}
      service.sendFile(
        chatId: f.chatId,
        id: f.id,
        me: f.me,
        file: ChatFile(
          path: ref.fullPath,
          url: url,
          name: f.pick.name,
          size: f.pick.size,
        ),
        replyTo: f.replyTo,
        retentionDays: f.retentionDays,
        onError: (_) => onError?.call("A document couldn't be sent."),
      );
      f.progress = 1;
      _changed(f.chatId);
      Future.delayed(const Duration(seconds: 5), () => _remove(f));
    } catch (e) {
      dev.log('Chat file upload failed: $e', name: 'ChatFileSender');
      if (!_isPending(f)) return;
      f.failed = true;
      _changed(f.chatId);
      onError?.call("A document couldn't be uploaded. Tap it to try again.");
    }
  }
}
