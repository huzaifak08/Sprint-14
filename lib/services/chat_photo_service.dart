import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:ui' as ui;
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:uuid/uuid.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/services/chat_service.dart';

/// Chat photos kept on this phone: their own small cache, so they can't
/// crowd out other images, and a photo not looked at for a week is dropped.
abstract final class ChatImageCache {
  static final manager = CacheManager(
    Config(
      'chat_images',
      stalePeriod: const Duration(days: 7),
      maxNrOfCacheObjects: 200,
    ),
  );

  /// Forgets one photo (deleted, cleared or disappeared).
  static Future<void> evict(String url) async {
    if (url.isEmpty) return;
    try {
      await manager.removeFile(url);
    } catch (_) {}
  }

  /// Forgets every chat photo (sign-out).
  static Future<void> clear() async {
    try {
      await manager.emptyCache();
    } catch (_) {}
  }
}

/// A photo made ready to send: a JPEG at most [maxSide] px on its shorter
/// side, with no location or other EXIF data, and a tiny preview.
class PreparedPhoto {
  final Uint8List bytes;
  final int width;
  final int height;

  /// A ~24 px JPEG, base64, shown blurred until the photo loads.
  final String thumb;

  const PreparedPhoto(this.bytes, this.width, this.height, this.thumb);

  static const maxSide = 1280;
  static const quality = 70;
}

/// Shrinks the picked file at [path] (turned upright; HEIC and PNG become
/// JPEG). Null if it can't be read as an image.
Future<PreparedPhoto?> preparePhoto(String path) async {
  final bytes = await FlutterImageCompress.compressWithFile(
    path,
    minWidth: PreparedPhoto.maxSide,
    minHeight: PreparedPhoto.maxSide,
    quality: PreparedPhoto.quality,
    format: CompressFormat.jpeg,
  );
  if (bytes == null || bytes.isEmpty) return null;
  final (width, height) = await _sizeOf(bytes);
  final tiny = await FlutterImageCompress.compressWithList(
    bytes,
    minWidth: 24,
    minHeight: 24,
    quality: 40,
    format: CompressFormat.jpeg,
  );
  final thumb = base64Encode(tiny);
  // Very long panoramas make a long preview: skip it rather than bloat the
  // message (the rules cap it).
  return PreparedPhoto(bytes, width, height, thumb.length < 7000 ? thumb : '');
}

/// Width and height from the file's header, without decoding the pixels.
Future<(int, int)> _sizeOf(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final descriptor = await ui.ImageDescriptor.encoded(buffer);
  final size = (descriptor.width, descriptor.height);
  descriptor.dispose();
  buffer.dispose();
  return size;
}

/// A photo on its way: shown in the chat with its progress until its
/// message is written, or with "tap to retry" if the upload failed.
class PendingPhoto {
  /// Also the message id, and the file name in chats/{chatId}/.
  final String id;
  final String chatId;
  final String me;
  final PreparedPhoto photo;
  final String caption;
  final ReplyRef? replyTo;
  final int retentionDays;
  final DateTime sentAt;

  /// Shared by photos sent together (null for a single photo).
  final String? album;

  double progress = 0;
  bool failed = false;
  bool _uploaded = false;
  String? _url;

  PendingPhoto({
    required this.id,
    required this.chatId,
    required this.me,
    required this.photo,
    required this.caption,
    required this.replyTo,
    required this.retentionDays,
    required this.sentAt,
    this.album,
  });
}

/// Uploads chat photos, then sends their messages. Lives outside the chat
/// screen, so a photo keeps uploading after you leave the chat.
class ChatPhotoSender {
  ChatPhotoSender._();
  static final instance = ChatPhotoSender._();

  static const _uuid = Uuid();
  final _pending = <String, ValueNotifier<List<PendingPhoto>>>{};

  ValueNotifier<List<PendingPhoto>> _of(String chatId) =>
      _pending.putIfAbsent(chatId, () => ValueNotifier(const []));

  /// The photos of [chatId] still on their way, oldest first.
  ValueListenable<List<PendingPhoto>> pendingFor(String chatId) => _of(chatId);

  void _changed(String chatId) {
    final n = _of(chatId);
    n.value = List.of(n.value);
  }

  void _remove(PendingPhoto p) {
    final n = _of(p.chatId);
    n.value = n.value.where((x) => x != p).toList();
  }

  /// Prepares and sends each of [photos] as its own message; [replyTo]
  /// goes on the first. [onError] hears what went wrong, in words.
  Future<void> send({
    required ChatService service,
    required ChatThread chat,
    required String me,
    required List<({String path, String caption})> photos,
    ReplyRef? replyTo,
    void Function(String message)? onError,
  }) async {
    var first = true;
    // Sent together: one album, shown as a grid from four photos on.
    final album = photos.length > 1 ? _uuid.v4() : null;
    for (final pick in photos) {
      PreparedPhoto? prepared;
      try {
        prepared = await preparePhoto(pick.path);
      } catch (e) {
        dev.log('Chat photo not prepared: $e', name: 'ChatPhotoSender');
      }
      if (prepared == null) {
        onError?.call("A photo couldn't be read.");
        continue;
      }
      final p = PendingPhoto(
        id: _uuid.v4(),
        chatId: chat.id,
        me: me,
        photo: prepared,
        caption: pick.caption.trim(),
        replyTo: first ? replyTo : null,
        retentionDays: chat.retentionDays,
        sentAt: DateTime.now(),
        album: album,
      );
      first = false;
      final n = _of(chat.id);
      n.value = [...n.value, p];
      unawaited(_upload(service, p, onError));
    }
  }

  /// Tries a failed photo again.
  void retry(
    ChatService service,
    PendingPhoto p, {
    void Function(String message)? onError,
  }) {
    if (!p.failed) return;
    unawaited(_upload(service, p, onError));
  }

  /// Gives up on a failed photo. If its file did upload, the bucket's
  /// clean-up rule removes it later.
  void discard(PendingPhoto p) => _remove(p);

  Future<void> _upload(
    ChatService service,
    PendingPhoto p,
    void Function(String message)? onError,
  ) async {
    p.failed = false;
    _changed(p.chatId);
    final ref = FirebaseStorage.instance.ref('chats/${p.chatId}/${p.id}');
    try {
      if (!p._uploaded) {
        final task = ref.putData(
          p.photo.bytes,
          SettableMetadata(
            contentType: 'image/jpeg',
            cacheControl: 'private, max-age=2592000',
          ),
        );
        final sub = task.snapshotEvents.listen((s) {
          if (s.totalBytes > 0) {
            p.progress = s.bytesTransferred / s.totalBytes;
            _changed(p.chatId);
          }
        }, onError: (_) {});
        try {
          await task;
        } finally {
          await sub.cancel();
        }
        p._uploaded = true;
      }
      final url = p._url ??= await ref.getDownloadURL();
      // My own photo shows from this copy: it's never downloaded again.
      try {
        await ChatImageCache.manager.putFile(
          url,
          p.photo.bytes,
          fileExtension: 'jpg',
        );
      } catch (_) {}
      service.sendImage(
        chatId: p.chatId,
        id: p.id,
        me: p.me,
        image: ChatImage(
          path: ref.fullPath,
          url: url,
          width: p.photo.width,
          height: p.photo.height,
          thumb: p.photo.thumb,
        ),
        text: p.caption,
        album: p.album,
        replyTo: p.replyTo,
        retentionDays: p.retentionDays,
        onError: (_) => onError?.call("A photo couldn't be sent."),
      );
      p.progress = 1;
      _changed(p.chatId);
      // The message shows in the chat a moment later; the chat hides this
      // one as soon as it does.
      Future.delayed(const Duration(seconds: 5), () => _remove(p));
    } catch (e) {
      dev.log('Chat photo upload failed: $e', name: 'ChatPhotoSender');
      p.failed = true;
      _changed(p.chatId);
      onError?.call("A photo couldn't be uploaded. Tap it to try again.");
    }
  }
}
