import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:io';
import 'dart:ui' as ui;
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import 'package:video_compress/video_compress.dart';
import 'package:digital_munshi/helpers/app_platform.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/services/chat_media.dart';
import 'package:digital_munshi/services/chat_service.dart';

/// Limits for chat videos: what can be picked, and what can be uploaded
/// after shrinking (the Storage rules allow up to 50 MB).
abstract final class ChatVideoLimits {
  static const maxDuration = Duration(minutes: 3);
  static const maxBytes = 48 * 1024 * 1024;

  /// The poster's shorter side, in px, and the most it may take in the
  /// message (the rules allow 40 000 characters).
  static const posterSide = 240;
  static const posterMaxChars = 38000;
}

/// A picked video, looked at before sending: its first frame and length.
class VideoPick {
  final String path;
  final Uint8List? frame;
  final Duration duration;
  const VideoPick(this.path, this.frame, this.duration);
}

/// Reads the length and first frame of the video at [path]. Null if it
/// can't be read as a video.
Future<VideoPick?> inspectVideo(String path) async {
  try {
    final info = await VideoCompress.getMediaInfo(path);
    final frame = await VideoCompress.getByteThumbnail(path, quality: 60);
    final ms = (info.duration ?? 0).round();
    return VideoPick(path, frame, Duration(milliseconds: ms));
  } catch (e) {
    dev.log('Chat video not read: $e', name: 'ChatVideoSender');
    return null;
  }
}

/// Deletes a picked or recorded video once it isn't needed, but only this
/// app's own temporary copy (the picker copies videos into the app's cache;
/// a recording lands there too): never a file in the phone's gallery.
void deleteTempCopy(String path) {
  if (!isPhoneApp) return; // a PC's picker gives the person's own file
  unawaited(() async {
    try {
      final temp = (await getTemporaryDirectory()).resolveSymbolicLinksSync();
      final file = File(path);
      if (!await file.exists()) return;
      final real = file.resolveSymbolicLinksSync();
      if (real.startsWith('$temp${Platform.pathSeparator}')) {
        await file.delete();
      }
    } catch (_) {}
  }());
}

/// A video made ready to send: an MP4 at most about 960x540, its shape,
/// length and a small poster frame.
class PreparedVideo {
  final String path;
  final int width;
  final int height;
  final int durationMs;
  final String poster;
  final int bytes;
  const PreparedVideo({
    required this.path,
    required this.width,
    required this.height,
    required this.durationMs,
    required this.poster,
    required this.bytes,
  });
}

/// Why a video couldn't be sent, in words.
class ChatVideoException implements Exception {
  final String message;
  const ChatVideoException(this.message);
  @override
  String toString() => message;
}

/// What a video is doing on its way out.
enum VideoStage { compressing, uploading, sent }

/// A video on its way: shown in the chat with its poster and progress
/// until its message is written, or "tap to retry" if it failed.
class PendingVideo {
  /// Also the message id, and the file name in chats/{chatId}/.
  final String id;
  final String chatId;
  final String me;
  final String source;
  final String caption;
  final ReplyRef? replyTo;
  final int retentionDays;
  final DateTime sentAt;

  /// The first frame of the picked video, shown until it's sent.
  final Uint8List? frame;
  final Duration duration;

  VideoStage stage = VideoStage.compressing;
  double progress = 0;
  bool failed = false;
  PreparedVideo? _prepared;
  bool _uploaded = false;
  String? _url;
  UploadTask? _task;

  PendingVideo({
    required this.id,
    required this.chatId,
    required this.me,
    required this.source,
    required this.caption,
    required this.replyTo,
    required this.retentionDays,
    required this.sentAt,
    required this.frame,
    required this.duration,
  });
}

/// Shrinks and uploads chat videos, then sends their messages. Lives
/// outside the chat screen, so a video keeps going after you leave.
/// Shrinking runs one video at a time (the encoder allows only one).
class ChatVideoSender {
  ChatVideoSender._();
  static final instance = ChatVideoSender._();

  static const _uuid = Uuid();
  final _pending = <String, ValueNotifier<List<PendingVideo>>>{};

  /// The video being shrunk now, so discarding it can stop the encoder.
  PendingVideo? _compressing;
  Future<void> _queue = Future.value();

  ValueNotifier<List<PendingVideo>> _of(String chatId) =>
      _pending.putIfAbsent(chatId, () => ValueNotifier(const []));

  /// The videos of [chatId] still on their way, oldest first.
  ValueListenable<List<PendingVideo>> pendingFor(String chatId) => _of(chatId);

  void _changed(String chatId) {
    final n = _of(chatId);
    n.value = List.of(n.value);
  }

  bool _isPending(PendingVideo v) => _of(v.chatId).value.contains(v);

  void _remove(PendingVideo v) {
    final n = _of(v.chatId);
    n.value = n.value.where((x) => x != v).toList();
    final prepared = v._prepared;
    if (prepared != null) _deleteQuietly(prepared.path);
  }

  void send({
    required ChatService service,
    required ChatThread chat,
    required String me,
    required VideoPick pick,
    String caption = '',
    ReplyRef? replyTo,
    void Function(String message)? onError,
  }) {
    final v = PendingVideo(
      id: _uuid.v4(),
      chatId: chat.id,
      me: me,
      source: pick.path,
      caption: caption.trim(),
      replyTo: replyTo,
      retentionDays: chat.retentionDays,
      sentAt: DateTime.now(),
      frame: pick.frame,
      duration: pick.duration,
    );
    final n = _of(chat.id);
    n.value = [...n.value, v];
    unawaited(_run(service, v, onError));
  }

  void retry(
    ChatService service,
    PendingVideo v, {
    void Function(String message)? onError,
  }) {
    if (!v.failed) return;
    unawaited(_run(service, v, onError));
  }

  /// Gives up on a video: stops shrinking it, or drops a failed one (an
  /// uploaded file is swept later).
  void discard(PendingVideo v) {
    if (_compressing == v) {
      unawaited(VideoCompress.cancelCompression().catchError((_) {}));
    }
    v._task?.cancel().catchError((_) => false);
    _remove(v);
    // Not while the encoder is still reading it (stopping takes a moment).
    if (_compressing != v) deleteTempCopy(v.source);
  }

  Future<void> _run(
    ChatService service,
    PendingVideo v,
    void Function(String message)? onError,
  ) async {
    v.failed = false;
    _changed(v.chatId);
    try {
      if (v._prepared == null) {
        v.stage = VideoStage.compressing;
        v.progress = 0;
        _changed(v.chatId);
        // One at a time: wait for the videos before this one.
        final done = Completer<void>();
        final before = _queue;
        _queue = done.future;
        try {
          await before;
          if (!_isPending(v)) return; // discarded while waiting
          v._prepared = await _prepare(v);
          // The shrunk copy is all that's needed now (retries reuse it).
          deleteTempCopy(v.source);
        } finally {
          done.complete();
        }
        if (!_isPending(v)) {
          _deleteQuietly(v._prepared?.path);
          return;
        }
      }
      await _upload(service, v, onError);
    } on ChatVideoException catch (e) {
      _remove(v);
      deleteTempCopy(v.source);
      onError?.call(e.message);
    } catch (e) {
      dev.log('Chat video failed: $e', name: 'ChatVideoSender');
      if (!_isPending(v)) {
        deleteTempCopy(v.source); // discarded while shrinking
        return;
      }
      v.failed = true;
      _changed(v.chatId);
      onError?.call("A video couldn't be sent. Tap it to try again.");
    }
  }

  Future<PreparedVideo> _prepare(PendingVideo v) async {
    _compressing = v;
    final sub = VideoCompress.compressProgress$.subscribe((p) {
      if (_compressing != v) return;
      v.progress = (p / 100).clamp(0.0, 1.0);
      _changed(v.chatId);
    });
    MediaInfo? out;
    try {
      out = await VideoCompress.compressVideo(
        v.source,
        quality: VideoQuality.Res960x540Quality,
        includeAudio: true,
        frameRate: 30,
      );
    } finally {
      sub.unsubscribe();
      _compressing = null;
    }
    final path = out?.path;
    if (out == null || path == null || out.isCancel == true) {
      throw StateError('Video not shrunk');
    }
    final file = File(path);
    final bytes = await file.length();
    if (bytes > ChatVideoLimits.maxBytes) {
      _deleteQuietly(path);
      throw const ChatVideoException(
        'That video is too big to send. Try a shorter one.',
      );
    }

    // The poster: a frame of the shrunk video (turned the right way up),
    // small enough to ride in the message. Its shape is the video's shape.
    final frame = await VideoCompress.getByteThumbnail(path, quality: 80);
    var width = out.width ?? 0;
    var height = out.height ?? 0;
    var poster = '';
    if (frame != null && frame.isNotEmpty) {
      final (w, h) = await _sizeOf(frame);
      if (w > 0 && h > 0) (width, height) = (w, h);
      final small = await FlutterImageCompress.compressWithList(
        frame,
        minWidth: ChatVideoLimits.posterSide,
        minHeight: ChatVideoLimits.posterSide,
        quality: 60,
        format: CompressFormat.jpeg,
      );
      final encoded = base64Encode(small);
      if (encoded.length < ChatVideoLimits.posterMaxChars) poster = encoded;
    }
    if (width <= 0 || height <= 0) (width, height) = (16, 9);
    final ms = (out.duration ?? v.duration.inMilliseconds.toDouble()).round();
    return PreparedVideo(
      path: path,
      width: width,
      height: height,
      durationMs: ms.clamp(1, 600000),
      poster: poster,
      bytes: bytes,
    );
  }

  Future<void> _upload(
    ChatService service,
    PendingVideo v,
    void Function(String message)? onError,
  ) async {
    final prepared = v._prepared!;
    v.stage = VideoStage.uploading;
    v.progress = 0;
    _changed(v.chatId);
    final ref = FirebaseStorage.instance.ref('chats/${v.chatId}/${v.id}');
    if (!v._uploaded) {
      final task = v._task = ref.putFile(
        File(prepared.path),
        SettableMetadata(
          contentType: 'video/mp4',
          cacheControl: 'private, max-age=2592000',
        ),
      );
      final sub = task.snapshotEvents.listen((s) {
        if (s.totalBytes > 0) {
          v.progress = s.bytesTransferred / s.totalBytes;
          _changed(v.chatId);
        }
      }, onError: (_) {});
      try {
        await task;
      } finally {
        await sub.cancel();
        v._task = null;
      }
      v._uploaded = true;
    }
    final url = v._url ??= await ref.getDownloadURL();
    if (!_isPending(v)) return; // cancelled (the file is swept later)
    // My own video plays from the shrunk copy: never downloaded.
    await ChatMedia.instance.keep(
      chatId: v.chatId,
      messageId: v.id,
      name: ChatMediaRef.videoName,
      from: prepared.path,
    );
    service.sendVideo(
      chatId: v.chatId,
      id: v.id,
      me: v.me,
      video: ChatVideo(
        path: ref.fullPath,
        url: url,
        width: prepared.width,
        height: prepared.height,
        durationMs: prepared.durationMs,
        poster: prepared.poster,
      ),
      text: v.caption,
      replyTo: v.replyTo,
      retentionDays: v.retentionDays,
      onError: (_) => onError?.call("A video couldn't be sent."),
    );
    v.stage = VideoStage.sent;
    v.progress = 1;
    _changed(v.chatId);
    // The message shows a moment later; the chat hides this one as soon
    // as it does. The shrunk copy isn't needed after that.
    Future.delayed(const Duration(seconds: 5), () => _remove(v));
  }
}

Future<(int, int)> _sizeOf(Uint8List bytes) async {
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    final size = (descriptor.width, descriptor.height);
    descriptor.dispose();
    buffer.dispose();
    return size;
  } catch (_) {
    return (0, 0);
  }
}

void _deleteQuietly(String? path) {
  if (path == null) return;
  File(path).delete().catchError((_) => File(path));
}
