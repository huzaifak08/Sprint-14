import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:digital_munshi/helpers/app_platform.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/services/chat_media.dart';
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
    final preview = Image.memory(
      bytes,
      fit: fit,
      gaplessPlayback: true,
      width: double.infinity,
      height: double.infinity,
    );
    return ClipRect(
      // Enlarged this much, it is soft without a blur too.
      child: GlassEffects.live
          ? ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 8, sigmaY: 8),
              child: preview,
            )
          : preview,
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
        child: ValueListenableBuilder<int>(
          valueListenable: ChatMedia.instance.revision,
          builder: (_, _, _) {
            final file = ChatMedia.instance.fileOf(reply.messageId);
            if (file == null) return fallback;
            return Image.file(
              file,
              // Wide enough that a landscape photo's height still fills
              // the square (cover crops the sides), so it stays sharp.
              cacheWidth: (size * dpr * 3).round(),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => fallback,
            );
          },
        ),
      ),
    );
  }
}

/// Asks for [media] to download by itself (as the settings allow) when
/// it's first shown.
class AutoFetchMedia extends StatefulWidget {
  final ChatMediaRef media;
  final Widget child;
  const AutoFetchMedia({super.key, required this.media, required this.child});

  @override
  State<AutoFetchMedia> createState() => _AutoFetchMediaState();
}

class _AutoFetchMediaState extends State<AutoFetchMedia> {
  @override
  void initState() {
    super.initState();
    ChatMedia.instance.autoFetch(widget.media);
  }

  @override
  void didUpdateWidget(AutoFetchMedia old) {
    super.didUpdateWidget(old);
    if (old.media.messageId != widget.media.messageId) {
      ChatMedia.instance.autoFetch(widget.media);
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// A tap on media: opens it when it's on the phone ([open]), stops it
/// while it downloads, and downloads it otherwise.
void tapChatMedia(
  ChatMediaRef media,
  ChatMediaState state,
  VoidCallback? open,
) {
  if (state.isReady) {
    open?.call();
  } else if (state.isDownloading) {
    ChatMedia.instance.cancel(media.messageId);
  } else if (!state.gone) {
    ChatMedia.instance.fetch(media).then((_) {}, onError: (_) {});
  }
}

/// Over a photo or video that isn't on the phone: a download button, its
/// progress (tap to stop), or "No longer available".
class MediaStatusOverlay extends StatelessWidget {
  final ChatMediaState state;
  final bool compact;
  const MediaStatusOverlay({
    super.key,
    required this.state,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final side = compact ? 36.0 : 48.0;
    if (state.gone) {
      return ColoredBox(
        color: Colors.black.withValues(alpha: 0.35),
        child: Center(
          child: compact
              ? const Icon(Icons.cloud_off_rounded, color: Colors.white70)
              : const PhotoMetaPill(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.cloud_off_rounded,
                        size: 15,
                        color: Colors.white,
                      ),
                      SizedBox(width: 6),
                      Text(
                        'No longer available',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      );
    }
    final progress = state.progress;
    return Center(
      child: Container(
        width: side,
        height: side,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.black.withValues(alpha: 0.45),
        ),
        child: progress == null
            ? Icon(
                Icons.arrow_downward_rounded,
                color: Colors.white,
                size: side * 0.55,
              )
            : Stack(
                alignment: Alignment.center,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(4),
                    child: SizedBox.expand(
                      child: CircularProgressIndicator(
                        value: progress > 0.02 ? progress : null,
                        strokeWidth: 2.5,
                        color: Colors.white,
                        backgroundColor: Colors.white24,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.close_rounded,
                    color: Colors.white,
                    size: side * 0.45,
                  ),
                ],
              ),
      ),
    );
  }
}

/// A chat photo from the phone, decoded [cacheWidth] px wide, over its
/// blurred preview; or the preview with [MediaStatusOverlay] until it's
/// downloaded. Tapping opens it ([onOpen]) or downloads it.
class ChatMediaPhoto extends StatelessWidget {
  final ChatMediaRef media;
  final ChatImage image;
  final String heroTag;
  final int cacheWidth;
  final bool compact;
  final VoidCallback? onOpen;

  const ChatMediaPhoto({
    super.key,
    required this.media,
    required this.image,
    required this.heroTag,
    required this.cacheWidth,
    this.compact = false,
    this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    return AutoFetchMedia(
      media: media,
      child: ValueListenableBuilder<ChatMediaState>(
        valueListenable: ChatMedia.instance.stateOf(media),
        builder: (context, state, _) {
          final file = state.file;
          return GestureDetector(
            onTap: () => tapChatMedia(media, state, onOpen),
            child: Stack(
              fit: StackFit.expand,
              children: [
                ChatThumb(thumb: image.thumb),
                if (file != null)
                  Hero(
                    tag: heroTag,
                    child: Image.file(
                      file,
                      cacheWidth: cacheWidth,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) => const Center(
                        child: Icon(
                          Icons.broken_image_outlined,
                          color: Colors.white70,
                        ),
                      ),
                    ),
                  )
                else
                  MediaStatusOverlay(state: state, compact: compact),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// A sent photo in a bubble. Decoded only as big as it's drawn, so a long
/// chat of photos stays light on memory.
class ChatPhoto extends StatelessWidget {
  final ChatMediaRef media;
  final ChatImage image;
  final String heroTag;
  final BorderRadius borderRadius;
  final VoidCallback? onTap;

  /// Drawn over the photo's corner (the time, when there's no caption).
  final Widget? overlay;

  const ChatPhoto({
    super.key,
    required this.media,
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
    return ClipRRect(
      borderRadius: borderRadius,
      child: SizedBox.fromSize(
        size: size,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ChatMediaPhoto(
              media: media,
              image: image,
              heroTag: heroTag,
              cacheWidth: (size.width * dpr).round(),
              onOpen: onTap,
            ),
            if (overlay != null)
              Positioned(right: 6, bottom: 6, child: overlay!),
          ],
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
typedef GalleryPhoto = ({
  ChatMediaRef media,
  ChatImage image,
  String heroTag,
  String subtitle,
});

/// Opens photos full screen at [initialIndex]: swipe between them, pinch
/// or double-tap to zoom.
Future<void> openChatPhotos(
  BuildContext context, {
  required List<GalleryPhoto> photos,
  int initialIndex = 0,
  required String title,
}) {
  return Navigator.of(context, rootNavigator: true).push(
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

  void _turn(int by) {
    final to = _index + by;
    if (to >= 0 && to < widget.photos.length) _pages.jumpToPage(to);
  }

  /// Without a touch screen: arrow keys and buttons turn the page, Esc
  /// closes.
  Widget _withKeys(Widget pages) {
    if (isPhoneApp) return pages;
    Widget button(int by) {
      final to = _index + by;
      if (to < 0 || to >= widget.photos.length) return const SizedBox.shrink();
      return Align(
        alignment: by < 0 ? Alignment.centerLeft : Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: IconButton.filled(
            tooltip: by < 0 ? 'Previous' : 'Next',
            style: IconButton.styleFrom(
              backgroundColor: Colors.black45,
              foregroundColor: Colors.white,
            ),
            onPressed: () => _turn(by),
            icon: Icon(
              by < 0 ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
            ),
          ),
        ),
      );
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _turn(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _turn(1),
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
      },
      child: Focus(
        autofocus: true,
        child: Stack(children: [pages, button(-1), button(1)]),
      ),
    );
  }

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
      body: _withKeys(
        PageView.builder(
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
  void initState() {
    super.initState();
    // Opened to look at it: download it whatever the settings say.
    ChatMedia.instance.fetch(widget.photo.media).then((_) {}, onError: (_) {});
  }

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
          child: ValueListenableBuilder<ChatMediaState>(
            valueListenable: ChatMedia.instance.stateOf(widget.photo.media),
            builder: (context, state, _) {
              final file = state.file;
              final preview = Center(
                child: AspectRatio(
                  aspectRatio: image.aspectRatio,
                  child: ChatThumb(thumb: image.thumb, fit: BoxFit.contain),
                ),
              );
              if (file == null) {
                return GestureDetector(
                  onTap: () => tapChatMedia(widget.photo.media, state, null),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      preview,
                      MediaStatusOverlay(state: state),
                    ],
                  ),
                );
              }
              return Hero(
                tag: widget.photo.heroTag,
                child: Image.file(
                  file,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => const Center(
                    child: Text(
                      "This photo can't be shown",
                      style: TextStyle(color: Colors.white70),
                    ),
                  ),
                ),
              );
            },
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
  final ChatMediaRef? media;
  final PendingPhoto? pending;
  final String heroTag;
  const AlbumTile.sent(
    ChatImage this.image,
    ChatMediaRef this.media,
    this.heroTag,
  ) : pending = null;
  const AlbumTile.uploading(PendingPhoto this.pending)
    : image = null,
      media = null,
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
        picture = ChatMediaPhoto(
          media: t.media!,
          image: t.image!,
          heroTag: t.heroTag,
          cacheWidth: (side * dpr).round(),
          compact: true,
          onOpen: () => onTap(i),
        );
      }
      final last = i == 3 && more > 0;
      return GestureDetector(
        onTap: pending != null
            ? (pending.failed ? () => onRetry(pending) : null)
            : (last ? () => onTap(i) : null),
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
      onSecondaryTap: onLongPress,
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
