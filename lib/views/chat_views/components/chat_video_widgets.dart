import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/services/chat_media.dart';
import 'package:digital_munshi/services/chat_video_service.dart';
import 'package:digital_munshi/views/chat_views/components/chat_photo_widgets.dart';
import 'package:digital_munshi/web/desktop_extras.dart';

/// Decoded posters, kept so a redraw reuses the same bytes.
final _posters = <String, Uint8List>{}; // insertion order = least recent

Uint8List? posterBytes(String base64) {
  if (base64.isEmpty) return null;
  final hit = _posters.remove(base64);
  if (hit != null) return _posters[base64] = hit;
  try {
    final bytes = base64Decode(base64);
    _posters[base64] = bytes;
    if (_posters.length > 120) _posters.remove(_posters.keys.first);
    return bytes;
  } catch (_) {
    return null;
  }
}

/// "0:42" on a dark pill, with a camera icon: a video's length.
class VideoLengthPill extends StatelessWidget {
  final Duration duration;
  const VideoLengthPill({super.key, required this.duration});

  @override
  Widget build(BuildContext context) {
    return PhotoMetaPill(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.videocam_rounded, size: 14, color: Colors.white),
          const SizedBox(width: 4),
          Text(
            voiceClock(duration.inMilliseconds),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// The round play button over a video.
class VideoPlayBadge extends StatelessWidget {
  final double size;
  const VideoPlayBadge({super.key, this.size = 54});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.black.withValues(alpha: 0.45),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.85),
          width: 2,
        ),
      ),
      child: Icon(
        Icons.play_arrow_rounded,
        color: Colors.white,
        size: size * 0.62,
      ),
    );
  }
}

/// A sent video in a bubble: its poster, its length, and a play button
/// once it's on the phone (a download button, its progress or "No longer
/// available" before).
class ChatVideoTile extends StatelessWidget {
  final ChatMediaRef media;
  final ChatVideo video;
  final BorderRadius borderRadius;

  /// Opens it (only once it's on the phone).
  final VoidCallback? onTap;

  /// Drawn in the bottom-right corner (the time, when there's no caption).
  final Widget? overlay;

  const ChatVideoTile({
    super.key,
    required this.media,
    required this.video,
    required this.borderRadius,
    this.onTap,
    this.overlay,
  });

  @override
  Widget build(BuildContext context) {
    final size = chatPhotoSize(context, video.aspectRatio);
    final poster = posterBytes(video.poster);
    return AutoFetchMedia(
      media: media,
      child: ValueListenableBuilder<ChatMediaState>(
        valueListenable: ChatMedia.instance.stateOf(media),
        builder: (context, state, _) => GestureDetector(
          onTap: () => tapChatMedia(media, state, onTap),
          child: ClipRRect(
            borderRadius: borderRadius,
            child: SizedBox.fromSize(
              size: size,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (poster != null)
                    Image.memory(
                      poster,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                    )
                  else
                    const ColoredBox(color: Color(0xFF1C1C1E)),
                  // A soft shade at the bottom so the pills read on light
                  // frames.
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.center,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Color(0x55000000)],
                      ),
                    ),
                  ),
                  if (state.isReady)
                    const Center(child: VideoPlayBadge())
                  else
                    MediaStatusOverlay(state: state),
                  Positioned(
                    left: 6,
                    bottom: 6,
                    child: VideoLengthPill(duration: video.duration),
                  ),
                  if (overlay != null)
                    Positioned(right: 6, bottom: 6, child: overlay!),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

extension on ChatVideo {
  Duration get duration => Duration(milliseconds: durationMs);
}

/// My video on its way: its first frame, "Compressing… / Uploading…" with
/// progress and a cancel button, or "tap to retry" if it failed.
class PendingVideoBubble extends StatelessWidget {
  final PendingVideo video;
  final Color bubbleColor;
  final Gradient? bubbleGradient;
  final Color textColor;
  final VoidCallback onRetry;
  final VoidCallback onDiscard;

  const PendingVideoBubble({
    super.key,
    required this.video,
    required this.bubbleColor,
    required this.textColor,
    required this.onRetry,
    required this.onDiscard,
    this.bubbleGradient,
  });

  @override
  Widget build(BuildContext context) {
    final size = chatPhotoSize(context, 16 / 9);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final failed = video.failed;
    final sending = video.stage == VideoStage.sent;
    final label = failed
        ? 'Tap to retry'
        : switch (video.stage) {
            VideoStage.compressing => 'Compressing ${_pct(video.progress)}',
            VideoStage.uploading => 'Uploading ${_pct(video.progress)}',
            VideoStage.sent => 'Sending…',
          };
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
              onTap: failed ? onRetry : null,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: SizedBox.fromSize(
                  size: size,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (video.frame != null)
                        Image.memory(
                          video.frame!,
                          fit: BoxFit.cover,
                          cacheWidth: (size.width * dpr).round(),
                          gaplessPlayback: true,
                        )
                      else
                        const ColoredBox(color: Color(0xFF1C1C1E)),
                      ColoredBox(
                        color: Colors.black.withValues(
                          alpha: failed ? 0.5 : 0.35,
                        ),
                      ),
                      Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (failed)
                              const Icon(
                                Icons.refresh_rounded,
                                color: Colors.white,
                                size: 36,
                              )
                            else
                              SizedBox(
                                width: 48,
                                height: 48,
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    SizedBox.expand(
                                      child: CircularProgressIndicator(
                                        value: sending || video.progress < 0.02
                                            ? null
                                            : video.progress,
                                        strokeWidth: 3,
                                        color: Colors.white,
                                        backgroundColor: Colors.white24,
                                      ),
                                    ),
                                    if (!sending)
                                      GestureDetector(
                                        onTap: onDiscard,
                                        child: const Icon(
                                          Icons.close_rounded,
                                          color: Colors.white,
                                          size: 24,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            const SizedBox(height: 8),
                            Text(
                              label,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Positioned(
                        left: 6,
                        bottom: 6,
                        child: VideoLengthPill(duration: video.duration),
                      ),
                      if (failed)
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
            if (video.caption.isNotEmpty)
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: size.width),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
                  child: Text(
                    video.caption,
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

  static String _pct(double p) => '${(p * 100).clamp(0, 100).round()}%';
}

/// Shows the picked video's first frame and length, with a caption box.
/// Returns the caption, or null if cancelled.
Future<String?> showVideoSendSheet(
  BuildContext context, {
  required VideoPick pick,
  required String toName,
}) {
  return Navigator.of(context).push<String>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => _VideoSendView(pick: pick, toName: toName),
    ),
  );
}

class _VideoSendView extends StatefulWidget {
  final VideoPick pick;
  final String toName;
  const _VideoSendView({required this.pick, required this.toName});

  @override
  State<_VideoSendView> createState() => _VideoSendViewState();
}

class _VideoSendViewState extends State<_VideoSendView> {
  final _caption = TextEditingController();

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final frame = widget.pick.frame;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: Text(
            'Send to ${widget.toName}',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          ),
        ),
        body: Column(
          children: [
            Expanded(
              child: Center(
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    if (frame != null)
                      Image.memory(frame, fit: BoxFit.contain)
                    else
                      const Icon(
                        Icons.movie_outlined,
                        color: Colors.white54,
                        size: 72,
                      ),
                    const VideoPlayBadge(size: 64),
                    Positioned(
                      left: 12,
                      bottom: 12,
                      child: VideoLengthPill(duration: widget.pick.duration),
                    ),
                  ],
                ),
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _caption,
                        maxLength: 1000,
                        minLines: 1,
                        maxLines: 4,
                        textCapitalization: TextCapitalization.sentences,
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          hintText: 'Add a caption…',
                          hintStyle: const TextStyle(color: Colors.white54),
                          counterText: '',
                          filled: true,
                          fillColor: Colors.white.withValues(alpha: 0.12),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: BorderSide.none,
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: BorderSide.none,
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    IconButton.filled(
                      tooltip: 'Send',
                      style: IconButton.styleFrom(
                        backgroundColor: theme.colorScheme.primary,
                        foregroundColor: theme.colorScheme.onPrimary,
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: () =>
                          Navigator.pop(context, _caption.text.trim()),
                      icon: const Icon(Icons.send_rounded),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Plays a chat video full screen, from [file] on the phone.
Future<void> openChatVideo(
  BuildContext context, {
  required File file,
  required ChatVideo video,
  required String title,
  String subtitle = '',
  String caption = '',
}) async {
  // There, in Windows' own player.
  if (DesktopExtras.app case final app?) {
    if (!await app.openFile(file.path)) {
      AppToast.error("The video couldn't be opened.");
    }
    return;
  }
  await Navigator.of(context).push(
    PageRouteBuilder<void>(
      opaque: false,
      barrierColor: Colors.black,
      transitionDuration: const Duration(milliseconds: 240),
      reverseTransitionDuration: const Duration(milliseconds: 200),
      pageBuilder: (_, _, _) => _VideoViewer(
        file: file,
        video: video,
        title: title,
        subtitle: subtitle,
        caption: caption,
      ),
      transitionsBuilder: (_, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
    ),
  );
}

class _VideoViewer extends StatefulWidget {
  final File file;
  final ChatVideo video;
  final String title;
  final String subtitle;
  final String caption;
  const _VideoViewer({
    required this.file,
    required this.video,
    required this.title,
    required this.subtitle,
    required this.caption,
  });

  @override
  State<_VideoViewer> createState() => _VideoViewerState();
}

class _VideoViewerState extends State<_VideoViewer> {
  late final VideoPlayerController _c;
  bool _controls = true;
  bool _failed = false;
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    _c = VideoPlayerController.file(widget.file);
    _c
        .initialize()
        .then((_) {
          if (!mounted) return;
          setState(() {});
          _c.play();
          _scheduleHide();
        })
        .catchError((Object e) {
          if (mounted) setState(() => _failed = true);
        });
  }

  @override
  void dispose() {
    _hide?.cancel();
    _c.dispose();
    super.dispose();
  }

  void _scheduleHide() {
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted && _c.value.isPlaying) setState(() => _controls = false);
    });
  }

  void _toggleControls() {
    setState(() => _controls = !_controls);
    if (_controls) _scheduleHide();
  }

  void _playPause() {
    final v = _c.value;
    if (v.isPlaying) {
      _c.pause();
      _hide?.cancel();
    } else {
      if (v.position >= v.duration && v.duration > Duration.zero) {
        _c.seekTo(Duration.zero);
      }
      _c.play();
      _scheduleHide();
    }
  }

  @override
  Widget build(BuildContext context) {
    final poster = posterBytes(widget.video.poster);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _toggleControls,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Center(
                child: AspectRatio(
                  aspectRatio: _c.value.isInitialized
                      ? _c.value.aspectRatio
                      : widget.video.aspectRatio,
                  child: _c.value.isInitialized
                      ? VideoPlayer(_c)
                      : poster != null
                      ? Image.memory(poster, fit: BoxFit.cover)
                      : const SizedBox.shrink(),
                ),
              ),
              ValueListenableBuilder<VideoPlayerValue>(
                valueListenable: _c,
                builder: (context, v, _) {
                  if (_failed || v.hasError) {
                    return const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          "This video couldn't be played.",
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white70),
                        ),
                      ),
                    );
                  }
                  final loading =
                      !v.isInitialized || (v.isBuffering && v.isPlaying);
                  final ended =
                      v.isInitialized &&
                      v.duration > Duration.zero &&
                      v.position >= v.duration &&
                      !v.isPlaying;
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      if (loading)
                        const Center(
                          child: SizedBox(
                            width: 46,
                            height: 46,
                            child: CircularProgressIndicator(
                              color: Colors.white,
                              strokeWidth: 3,
                            ),
                          ),
                        )
                      else
                        Center(
                          child: AnimatedOpacity(
                            opacity: _controls || ended ? 1 : 0,
                            duration: const Duration(milliseconds: 180),
                            child: IgnorePointer(
                              ignoring: !_controls && !ended,
                              child: GestureDetector(
                                onTap: _playPause,
                                child: Container(
                                  width: 68,
                                  height: 68,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: Colors.black.withValues(alpha: 0.45),
                                  ),
                                  child: Icon(
                                    ended
                                        ? Icons.replay_rounded
                                        : v.isPlaying
                                        ? Icons.pause_rounded
                                        : Icons.play_arrow_rounded,
                                    color: Colors.white,
                                    size: 42,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      _Bars(
                        visible: _controls || ended,
                        title: widget.title,
                        subtitle: widget.subtitle,
                        caption: widget.caption,
                        value: v,
                        onSeek: (d) {
                          _c.seekTo(d);
                          _scheduleHide();
                        },
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The top bar (close, who and when) and the bottom bar (caption, time
/// and the seek bar) of the video viewer.
class _Bars extends StatelessWidget {
  final bool visible;
  final String title;
  final String subtitle;
  final String caption;
  final VideoPlayerValue value;
  final ValueChanged<Duration> onSeek;

  const _Bars({
    required this.visible,
    required this.title,
    required this.subtitle,
    required this.caption,
    required this.value,
    required this.onSeek,
  });

  @override
  Widget build(BuildContext context) {
    final total = value.duration.inMilliseconds;
    final pos = value.position.inMilliseconds.clamp(0, total > 0 ? total : 0);
    const shade = [Color(0xAA000000), Colors.transparent];
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: const Duration(milliseconds: 180),
        child: Column(
          children: [
            DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: shade,
                ),
              ),
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(4, 4, 16, 12),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(
                          Icons.close_rounded,
                          color: Colors.white,
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 16,
                              ),
                            ),
                            if (subtitle.isNotEmpty)
                              Text(
                                subtitle,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12.5,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const Spacer(),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: shade,
                ),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (caption.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            caption,
                            maxLines: 4,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                            ),
                          ),
                        ),
                      Row(
                        children: [
                          _clock(pos),
                          Expanded(
                            child: SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                trackHeight: 3,
                                activeTrackColor: Colors.white,
                                inactiveTrackColor: Colors.white30,
                                thumbColor: Colors.white,
                                overlayColor: Colors.white24,
                                thumbShape: const RoundSliderThumbShape(
                                  enabledThumbRadius: 7,
                                ),
                              ),
                              child: Slider(
                                value: total > 0 ? pos / total : 0,
                                onChanged: total > 0
                                    ? (f) => onSeek(
                                        Duration(
                                          milliseconds: (f * total).round(),
                                        ),
                                      )
                                    : null,
                              ),
                            ),
                          ),
                          _clock(total),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _clock(int ms) => Text(
    voiceClock(ms),
    style: const TextStyle(
      color: Colors.white,
      fontSize: 12.5,
      fontWeight: FontWeight.w600,
      fontFeatures: [FontFeature.tabularFigures()],
    ),
  );
}
