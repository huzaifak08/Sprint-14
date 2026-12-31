import 'dart:async';
import 'dart:developer' as dev;
import 'dart:io';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:open_filex/open_filex.dart';
import 'package:uuid/uuid.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/services/chat_media.dart';
import 'package:digital_munshi/services/chat_service.dart';
import 'package:digital_munshi/services/chat_video_service.dart';
import 'package:digital_munshi/web/desktop_extras.dart';

/// Opens chat documents, downloading them into [ChatMedia] first.
abstract final class ChatFileOpener {
  /// Opens [media]'s document. Returns an error in words, or null.
  static Future<String?> open(ChatMediaRef media) async {
    File local;
    try {
      local = await ChatMedia.instance.fetch(media);
    } on ChatMediaGone {
      return 'This document is no longer available.';
    } catch (e) {
      if (ChatMedia.isCancel(e)) return null;
      return "The document couldn't be downloaded.";
    }
    try {
      if (DesktopExtras.app case final app?) {
        return await app.openFile(local.path)
            ? null
            : "The document couldn't be opened.";
      }
      final r = await OpenFilex.open(local.path);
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
      // My own copy opens without downloading it.
      await ChatMedia.instance.keep(
        chatId: f.chatId,
        messageId: f.id,
        name: f.pick.name,
        from: f.pick.path,
      );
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
