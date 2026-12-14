import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/services/chat_photo_service.dart';

/// The size a photo takes in a bubble: as wide as a bubble allows, its own
/// shape, with very tall or very wide photos cropped to a sensible box.
Size chatPhotoSize(BuildContext context, double aspectRatio) {
  final width = math.min(MediaQuery.sizeOf(context).width * 0.68, 300.0);
  return Size(width, width / aspectRatio.clamp(0.62, 1.9));
}

/// Decoded tiny previews, kept so a redraw reuses the same bytes (and so
/// the same decoded image).
final _thumbs = <String, Uint8List>{}; // insertion order = least recent first

Uint8List? _thumbBytes(String base64) {
  if (base64.isEmpty) return null;
  final hit = _thumbs.remove(base64);
  if (hit != null) return _thumbs[base64] = hit;
  try {
    final bytes = base64Decode(base64);
    _thumbs[base64] = bytes;
    if (_thumbs.length > 300) _thumbs.remove(_thumbs.keys.first);
    return bytes;
  } catch (_) {
    return null;
  }
}

/// A photo's tiny preview, blurred, filling its box (or a plain tint).
class ChatThumb extends StatelessWidget {
  final String thumb;
  final BoxFit fit;
  const ChatThumb({super.key, required this.thumb, this.fit = BoxFit.cover});

  @override
  Widget build(BuildContext context) {
    final bytes = _thumbBytes(thumb);
    final tint = Theme.of(
      context,
    ).colorScheme.onSurface.withValues(alpha: 0.08);
    if (bytes == null) return ColoredBox(color: tint);
    return ClipRect(
      child: ImageFiltered(
        imageFilter: ui.ImageFilter.blur(sigmaX: 8, sigmaY: 8),
        child: Image.memory(
          bytes,
          fit: fit,
          gaplessPlayback: true,
          width: double.infinity,
          height: double.infinity,
        ),
      ),
    );
  }
}

/// A quoted photo, small and sharp: the photo itself (from the phone's
/// cache, decoded at this size), or its blurred preview once it's gone.
class ReplyThumb extends StatelessWidget {
  final ReplyRef reply;
  final double size;
  const ReplyThumb({super.key, required this.reply, this.size = 40});

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    // A quoted video carries its poster: sharp already, no download.
    if (reply.type == ChatMessageType.video) {
      final poster = _thumbBytes(reply.thumb);
      return ClipRRect(
        borderRadius: BorderRadius.circular(9),
        child: SizedBox(
          width: size,
          height: size,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (poster != null)
                Image.memory(
                  poster,
                  fit: BoxFit.cover,
                  cacheWidth: (size * dpr * 3).round(),
                  gaplessPlayback: true,
                )
              else
                const ColoredBox(color: Color(0xFF1C1C1E)),
              const Center(
                child: Icon(
                  Icons.play_circle_fill_rounded,
                  color: Colors.white,
                  size: 18,
                ),
              ),
            ],
          ),
        ),
      );
    }
    final fallback = ChatThumb(thumb: reply.thumb);
    return ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: SizedBox(
        width: size,
        height: size,
        child: reply.url.isEmpty
            ? fallback
            : CachedNetworkImage(
                imageUrl: reply.url,
                cacheManager: ChatImageCache.manager,
                // Wide enough that a landscape photo's height still fills
                // the square (cover crops the sides), so it stays sharp.
                memCacheWidth: (size * dpr * 3).round(),
                fit: BoxFit.cover,
                fadeInDuration: const Duration(milliseconds: 120),
                placeholder: (_, _) => fallback,
                errorWidget: (_, _, _) => fallback,
              ),
      ),
    );
  }
}

/// A sent photo in a bubble. Decoded only as big as it's drawn, so a long
/// chat of photos stays light on memory.
class ChatPhoto extends StatelessWidget {
  final ChatImage image;
  final String heroTag;
  final BorderRadius borderRadius;
  final VoidCallback? onTap;

  /// Drawn over the photo's corner (the time, when there's no caption).
  final Widget? overlay;

  const ChatPhoto({
    super.key,
    required this.image,
    required this.heroTag,
    required this.borderRadius,
    this.onTap,
    this.overlay,
  });

  @override
  Widget build(BuildContext context) {
    final size = chatPhotoSize(context, image.aspectRatio);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: borderRadius,
        child: SizedBox.fromSize(
          size: size,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ChatThumb(thumb: image.thumb),
              Hero(
                tag: heroTag,
                child: CachedNetworkImage(
                  imageUrl: image.url,
                  cacheManager: ChatImageCache.manager,
                  memCacheWidth: (size.width * dpr).round(),
                  fit: BoxFit.cover,
                  fadeInDuration: const Duration(milliseconds: 180),
                  placeholder: (_, _) => const SizedBox.shrink(),
                  errorWidget: (_, _, _) => const Center(
                    child: Icon(
                      Icons.broken_image_outlined,
                      color: Colors.white70,
                    ),
                  ),
                ),
              ),
              if (overlay != null)
                Positioned(right: 6, bottom: 6, child: overlay!),
            ],
          ),
        ),
      ),
    );
  }
}

/// The time (and tick) over a photo with no caption: white on a dark pill.
class PhotoMetaPill extends StatelessWidget {
  final Widget child;
  const PhotoMetaPill({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(10),
      ),
      child: child,
    );
  }
}

/// My photo while it uploads: shown from memory, with its progress, or
/// "tap to retry" (and a discard button) if the upload failed.
class PendingPhotoBubble extends StatelessWidget {
  final PendingPhoto photo;
  final Color bubbleColor;
  final Gradient? bubbleGradient;
  final Color textColor;
  final VoidCallback onRetry;
  final VoidCallback onDiscard;

  const PendingPhotoBubble({
    super.key,
    required this.photo,
    required this.bubbleColor,
    required this.textColor,
    required this.onRetry,
    required this.onDiscard,
    this.bubbleGradient,
  });

  @override
  Widget build(BuildContext context) {
    final p = photo.photo;
    final size = chatPhotoSize(context, p.height == 0 ? 1 : p.width / p.height);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    const radius = BorderRadius.only(
      topLeft: Radius.circular(20),
      topRight: Radius.circular(20),
      bottomLeft: Radius.circular(20),
      bottomRight: Radius.circular(6),
    );
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        margin: const EdgeInsets.only(top: 6, bottom: 2),
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: bubbleGradient == null ? bubbleColor : null,
          gradient: bubbleGradient,
          borderRadius: radius,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              onTap: photo.failed ? onRetry : null,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: SizedBox.fromSize(
                  size: size,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.memory(
                        p.bytes,
                        fit: BoxFit.cover,
                        cacheWidth: (size.width * dpr).round(),
                        gaplessPlayback: true,
                      ),
                      ColoredBox(
                        color: Colors.black.withValues(
                          alpha: photo.failed ? 0.45 : 0.25,
                        ),
                      ),
                      Center(
                        child: photo.failed
                            ? const Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.refresh_rounded,
                                    color: Colors.white,
                                    size: 34,
                                  ),
                                  SizedBox(height: 4),
                                  Text(
                                    'Tap to retry',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              )
                            : SizedBox(
                                width: 44,
                                height: 44,
                                child: CircularProgressIndicator(
                                  value: photo.progress > 0.02
                                      ? photo.progress
                                      : null,
                                  strokeWidth: 3,
                                  color: Colors.white,
                                  backgroundColor: Colors.white24,
                                ),
                              ),
                      ),
                      if (photo.failed)
                        Positioned(
                          top: 4,
                          right: 4,
                          child: IconButton(
                            tooltip: 'Discard',
                            onPressed: onDiscard,
                            icon: const Icon(
                              Icons.close_rounded,
                              color: Colors.white,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (photo.caption.isNotEmpty)
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: size.width),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
                  child: Text(
                    photo.caption,
                    style: TextStyle(
                      color: textColor,
                      fontSize: 15.5,
                      height: 1.3,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// One photo of a full-screen gallery.
typedef GalleryPhoto = ({ChatImage image, String heroTag, String subtitle});

/// Opens photos full screen at [initialIndex]: swipe between them, pinch
/// or double-tap to zoom.
Future<void> openChatPhotos(
  BuildContext context, {
  required List<GalleryPhoto> photos,
  int initialIndex = 0,
  required String title,
}) {
  return Navigator.of(context).push(
    PageRouteBuilder<void>(
      opaque: false,
      barrierColor: Colors.black,
      transitionDuration: const Duration(milliseconds: 260),
      reverseTransitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, _, _) => _PhotoViewer(
        photos: photos,
        initialIndex: initialIndex.clamp(0, photos.length - 1),
        title: title,
      ),
      transitionsBuilder: (_, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
    ),
  );
}

class _PhotoViewer extends StatefulWidget {
  final List<GalleryPhoto> photos;
  final int initialIndex;
  final String title;

  const _PhotoViewer({
    required this.photos,
    required this.initialIndex,
    required this.title,
  });

  @override
  State<_PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<_PhotoViewer> {
  late final _pages = PageController(initialPage: widget.initialIndex);
  late int _index = widget.initialIndex;

  /// Zoomed in: swiping pans the photo instead of turning the page.
  bool _zoomed = false;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final photo = widget.photos[_index];
    final many = widget.photos.length > 1;
    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.black.withValues(alpha: 0.35),
        foregroundColor: Colors.white,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.title,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            Text(
              many
                  ? '${_index + 1} of ${widget.photos.length}  •  ${photo.subtitle}'
                  : photo.subtitle,
              style: const TextStyle(fontSize: 12, color: Colors.white70),
            ),
          ],
        ),
      ),
      body: PageView.builder(
        controller: _pages,
        physics: _zoomed
            ? const NeverScrollableScrollPhysics()
            : const PageScrollPhysics(),
        itemCount: widget.photos.length,
        onPageChanged: (i) => setState(() {
          _index = i;
          _zoomed = false;
        }),
        itemBuilder: (_, i) => _ZoomablePhoto(
          photo: widget.photos[i],
          onZoomChanged: (z) {
            if (z != _zoomed) setState(() => _zoomed = z);
          },
        ),
      ),
    );
  }
}

class _ZoomablePhoto extends StatefulWidget {
  final GalleryPhoto photo;
  final ValueChanged<bool> onZoomChanged;
  const _ZoomablePhoto({required this.photo, required this.onZoomChanged});

  @override
  State<_ZoomablePhoto> createState() => _ZoomablePhotoState();
}

class _ZoomablePhotoState extends State<_ZoomablePhoto> {
  final _zoom = TransformationController();
  TapDownDetails? _doubleTap;

  @override
  void dispose() {
    _zoom.dispose();
    super.dispose();
  }

  bool get _isZoomed => _zoom.value.getMaxScaleOnAxis() > 1.01;

  void _toggleZoom() {
    if (_isZoomed) {
      _zoom.value = Matrix4.identity();
    } else {
      final at = _doubleTap?.localPosition ?? Offset.zero;
      _zoom.value = Matrix4.identity()
        ..translateByDouble(-at.dx * 1.5, -at.dy * 1.5, 0, 1)
        ..scaleByDouble(2.5, 2.5, 1, 1);
    }
    widget.onZoomChanged(_isZoomed);
  }

  @override
  Widget build(BuildContext context) {
    final image = widget.photo.image;
    return GestureDetector(
      onDoubleTapDown: (d) => _doubleTap = d,
      onDoubleTap: _toggleZoom,
      child: InteractiveViewer(
        transformationController: _zoom,
        maxScale: 5,
        onInteractionEnd: (_) => widget.onZoomChanged(_isZoomed),
        child: SizedBox.expand(
          child: Hero(
            tag: widget.photo.heroTag,
            child: CachedNetworkImage(
              imageUrl: image.url,
              cacheManager: ChatImageCache.manager,
              fit: BoxFit.contain,
              placeholder: (_, _) => Center(
                child: AspectRatio(
                  aspectRatio: image.aspectRatio,
                  child: ChatThumb(thumb: image.thumb, fit: BoxFit.contain),
                ),
              ),
              errorWidget: (_, _, _) => const Center(
                child: Text(
                  'This photo is no longer available',
                  style: TextStyle(color: Colors.white70),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------ albums

/// Four or more photos sent together show as one grid, as in WhatsApp.
const chatAlbumMin = 4;

/// One tile of an album: a sent photo, or mine still uploading.
class AlbumTile {
  final ChatImage? image;
  final PendingPhoto? pending;
  final String heroTag;
  const AlbumTile.sent(ChatImage this.image, this.heroTag) : pending = null;
  const AlbumTile.uploading(PendingPhoto this.pending)
    : image = null,
      heroTag = '';
}

/// Photos sent together: a 2×2 grid in one bubble, "+N" on the last tile
/// when there are more, and the time in the corner.
class PhotoAlbumBubble extends StatelessWidget {
  final List<AlbumTile> tiles;
  final bool mine;
  final Color color;
  final Gradient? gradient;
  final Color? border;
  final bool highlighted;

  /// Time (and tick) over the grid's corner.
  final Widget meta;
  final ValueChanged<int> onTap;
  final ValueChanged<PendingPhoto> onRetry;
  final VoidCallback onLongPress;

  const PhotoAlbumBubble({
    super.key,
    required this.tiles,
    required this.mine,
    required this.color,
    required this.meta,
    required this.onTap,
    required this.onRetry,
    required this.onLongPress,
    this.gradient,
    this.border,
    this.highlighted = false,
  });

  @override
  Widget build(BuildContext context) {
    const gap = 3.0;
    final width = chatPhotoSize(context, 1).width;
    final side = (width - gap) / 2;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final more = tiles.length - 4;
    final accent = Theme.of(context).colorScheme.primary;

    Widget tile(int i) {
      final t = tiles[i];
      final pending = t.pending;
      Widget picture;
      if (pending != null) {
        picture = Stack(
          fit: StackFit.expand,
          children: [
            Image.memory(
              pending.photo.bytes,
              fit: BoxFit.cover,
              cacheWidth: (side * dpr).round(),
              gaplessPlayback: true,
            ),
            ColoredBox(
              color: Colors.black.withValues(
                alpha: pending.failed ? 0.45 : 0.25,
              ),
            ),
            Center(
              child: pending.failed
                  ? const Icon(
                      Icons.refresh_rounded,
                      color: Colors.white,
                      size: 30,
                    )
                  : SizedBox(
                      width: 30,
                      height: 30,
                      child: CircularProgressIndicator(
                        value: pending.progress > 0.02
                            ? pending.progress
                            : null,
                        strokeWidth: 2.5,
                        color: Colors.white,
                        backgroundColor: Colors.white24,
                      ),
                    ),
            ),
          ],
        );
      } else {
        final image = t.image!;
        picture = Stack(
          fit: StackFit.expand,
          children: [
            ChatThumb(thumb: image.thumb),
            Hero(
              tag: t.heroTag,
              child: CachedNetworkImage(
                imageUrl: image.url,
                cacheManager: ChatImageCache.manager,
                memCacheWidth: (side * dpr).round(),
                fit: BoxFit.cover,
                fadeInDuration: const Duration(milliseconds: 180),
                placeholder: (_, _) => const SizedBox.shrink(),
                errorWidget: (_, _, _) => const Center(
                  child: Icon(
                    Icons.broken_image_outlined,
                    color: Colors.white70,
                  ),
                ),
              ),
            ),
          ],
        );
      }
      final last = i == 3 && more > 0;
      return GestureDetector(
        onTap: pending != null
            ? (pending.failed ? () => onRetry(pending) : null)
            : () => onTap(i),
        child: SizedBox(
          width: side,
          height: side,
          child: Stack(
            fit: StackFit.expand,
            children: [
              picture,
              if (last)
                ColoredBox(
                  color: Colors.black.withValues(alpha: 0.5),
                  child: Center(
                    child: Text(
                      '+$more',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 26,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    final grid = ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(
        width: width,
        height: width,
        child: Stack(
          children: [
            Column(
              children: [
                Row(
                  children: [
                    tile(0),
                    const SizedBox(width: gap),
                    tile(1),
                  ],
                ),
                const SizedBox(height: gap),
                Row(
                  children: [
                    tile(2),
                    const SizedBox(width: gap),
                    tile(3),
                  ],
                ),
              ],
            ),
            Positioned(right: 6, bottom: 6, child: PhotoMetaPill(child: meta)),
          ],
        ),
      ),
    );

    final radius = BorderRadius.only(
      topLeft: const Radius.circular(20),
      topRight: const Radius.circular(20),
      bottomLeft: Radius.circular(mine ? 20 : 6),
      bottomRight: Radius.circular(mine ? 6 : 20),
    );
    return GestureDetector(
      onLongPress: onLongPress,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 350),
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: highlighted
              ? Color.alphaBlend(accent.withValues(alpha: 0.35), color)
              : (gradient == null ? color : null),
          gradient: highlighted ? null : gradient,
          borderRadius: radius,
          border: border == null ? null : Border.all(color: border!),
        ),
        child: grid,
      ),
    );
  }
}
