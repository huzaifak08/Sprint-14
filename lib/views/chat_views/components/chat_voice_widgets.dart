import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/services/chat_media.dart';
import 'package:digital_munshi/services/chat_voice_service.dart';
import 'package:digital_munshi/views/chat_views/components/chat_common.dart';

/// Blue of a played voice note's mic, as in WhatsApp.
const voicePlayedBlue = Color(0xFF34B7F1);

/// Bars of a voice note, the played part brighter, with a round thumb at
/// the play position (when [showThumb]).
class VoiceWaveformPainter extends CustomPainter {
  final List<int> bars;
  final double progress;
  final Color played;
  final Color unplayed;
  final bool showThumb;

  VoiceWaveformPainter({
    required this.bars,
    required this.progress,
    required this.played,
    required this.unplayed,
    this.showThumb = true,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final values = bars.isEmpty ? List.filled(40, 12) : bars;
    final n = values.length;
    final slot = size.width / n;
    final barWidth = math.max(1.5, slot * 0.55);
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = barWidth;
    final mid = size.height / 2;
    for (var i = 0; i < n; i++) {
      final x = slot * i + slot / 2;
      final h = math.max(3.0, size.height * (values[i] / 100));
      paint.color = (i + 0.5) / n <= progress ? played : unplayed;
      canvas.drawLine(Offset(x, mid - h / 2), Offset(x, mid + h / 2), paint);
    }
    if (showThumb) {
      final x = (size.width * progress).clamp(5.0, size.width - 5);
      canvas.drawCircle(Offset(x, mid), 6, Paint()..color = played);
    }
  }

  @override
  bool shouldRepaint(VoiceWaveformPainter old) =>
      old.progress != progress ||
      old.bars != bars ||
      old.played != played ||
      old.unplayed != unplayed ||
      old.showThumb != showThumb;
}

/// The width of a voice bubble's contents.
double voiceBubbleWidth(BuildContext context) =>
    math.min(MediaQuery.sizeOf(context).width * 0.70, 290.0);

/// A voice note in a bubble: the sender's picture (with a mic that turns
/// blue once played), play/pause, a waveform to drag through, the length
/// or position, and the speed while it plays.
class VoiceMessageBody extends StatelessWidget {
  final String chatId;
  final ChatMessage message;
  final bool mine;

  /// Text colour on this bubble.
  final Color foreground;

  /// The played part of the waveform (and the play button).
  final Color accent;

  /// The time and tick, bottom right.
  final Widget meta;

  /// First time this note starts playing (to mark the other's note played).
  final VoidCallback? onFirstPlay;

  const VoiceMessageBody({
    super.key,
    required this.chatId,
    required this.message,
    required this.mine,
    required this.foreground,
    required this.accent,
    required this.meta,
    this.onFirstPlay,
  });

  ChatVoice get _voice => message.voice!;

  ChatMediaRef get _media => ChatMediaRef.of(chatId, message)!;

  Future<void> _play(BuildContext context, {double? fraction}) async {
    final player = ChatVoicePlayer.instance;
    final s = player.state.value;
    if (s.messageId == message.id && s.playing && fraction == null) {
      await player.pause();
      return;
    }
    if (s.messageId != message.id) onFirstPlay?.call();
    try {
      await player.play(
        chatId: chatId,
        messageId: message.id,
        voice: _voice,
        media: _media,
        fraction: fraction,
      );
    } on ChatMediaGone {
      AppToast.error('This voice message is no longer available.');
    } catch (_) {
      AppToast.error("This voice message can't be played.");
    }
  }

  void _seekTo(BuildContext context, double dx, double width) {
    final fraction = (dx / width).clamp(0.0, 1.0);
    final s = ChatVoicePlayer.instance.state.value;
    if (s.messageId == message.id && !s.loading) {
      ChatVoicePlayer.instance.seek(fraction);
    } else {
      _play(context, fraction: fraction);
    }
  }

  @override
  Widget build(BuildContext context) {
    final played = message.playedAt != null;
    final width = voiceBubbleWidth(context);
    return ValueListenableBuilder<ChatMediaState>(
      valueListenable: ChatMedia.instance.stateOf(_media),
      builder: (context, media, _) => ValueListenableBuilder<VoicePlayback>(
        valueListenable: ChatVoicePlayer.instance.state,
        builder: (context, s, _) {
          final gone = media.gone;
          final current = s.messageId == message.id;
          final playing = current && s.playing;
          final loading = current && s.loading;
          final progress = current ? s.fraction : 0.0;
          final shown = current && (s.playing || s.position > Duration.zero)
              ? s.position
              : _voice.duration;

          final avatar = current
              ? _SpeedPill(color: accent, onColor: foreground)
              : _VoiceAvatar(
                  uid: message.senderId,
                  badge: played
                      ? voicePlayedBlue
                      : foreground.withValues(alpha: 0.55),
                );

          final button = SizedBox(
            width: 40,
            height: 40,
            child: gone
                ? Tooltip(
                    message: 'No longer available',
                    child: Icon(
                      Icons.cloud_off_rounded,
                      size: 24,
                      color: foreground.withValues(alpha: 0.5),
                    ),
                  )
                : loading || media.isDownloading
                ? Padding(
                    padding: const EdgeInsets.all(10),
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: accent,
                    ),
                  )
                : IconButton(
                    padding: EdgeInsets.zero,
                    iconSize: 34,
                    color: accent,
                    tooltip: playing ? 'Pause' : 'Play',
                    icon: Icon(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    ),
                    onPressed: () => _play(context),
                  ),
          );

          final wave = Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 10),
                LayoutBuilder(
                  builder: (context, box) => GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (d) =>
                        _seekTo(context, d.localPosition.dx, box.maxWidth),
                    onHorizontalDragStart: (d) =>
                        _seekTo(context, d.localPosition.dx, box.maxWidth),
                    onHorizontalDragUpdate: (d) =>
                        _seekTo(context, d.localPosition.dx, box.maxWidth),
                    child: SizedBox(
                      height: 28,
                      width: box.maxWidth,
                      child: CustomPaint(
                        painter: VoiceWaveformPainter(
                          bars: _voice.waveform,
                          progress: progress,
                          played: accent,
                          unplayed: foreground.withValues(alpha: 0.32),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Text(
                      gone
                          ? 'No longer available'
                          : voiceClock(shown.inMilliseconds),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: foreground.withValues(alpha: 0.65),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const Spacer(),
                    meta,
                  ],
                ),
              ],
            ),
          );

          return SizedBox(
            width: width,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: mine
                  ? [
                      button,
                      const SizedBox(width: 2),
                      wave,
                      const SizedBox(width: 10),
                      avatar,
                    ]
                  : [
                      avatar,
                      const SizedBox(width: 8),
                      button,
                      const SizedBox(width: 2),
                      wave,
                    ],
            ),
          );
        },
      ),
    );
  }
}

/// The sender's picture with a small mic badge.
class _VoiceAvatar extends StatelessWidget {
  final String uid;
  final Color badge;
  const _VoiceAvatar({required this.uid, required this.badge});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 46,
      height: 46,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          ChatAvatar(uid: uid, size: 46),
          Positioned(
            right: -3,
            bottom: -2,
            child: Icon(Icons.mic_rounded, size: 20, color: badge),
          ),
        ],
      ),
    );
  }
}

/// "1×" / "1.5×" / "2×" while a note plays; tap to change.
class _SpeedPill extends StatelessWidget {
  final Color color;
  final Color onColor;
  const _SpeedPill({required this.color, required this.onColor});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 46,
      height: 46,
      child: Center(
        child: ValueListenableBuilder<double>(
          valueListenable: ChatVoicePlayer.instance.speed,
          builder: (context, speed, _) => Material(
            color: onColor.withValues(alpha: 0.16),
            shape: const StadiumBorder(),
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: ChatVoicePlayer.instance.cycleSpeed,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                child: Text(
                  '${speed == speed.roundToDouble() ? speed.toInt() : speed}×',
                  style: TextStyle(
                    color: onColor,
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// My voice note while it uploads: progress where the play button goes, or
/// "tap to retry" and discard if it failed.
class PendingVoiceBubble extends StatelessWidget {
  final PendingVoice voice;
  final Color bubbleColor;
  final Gradient? bubbleGradient;
  final Color textColor;
  final VoidCallback onRetry;
  final VoidCallback onDiscard;

  const PendingVoiceBubble({
    super.key,
    required this.voice,
    required this.bubbleColor,
    required this.textColor,
    required this.onRetry,
    required this.onDiscard,
    this.bubbleGradient,
  });

  @override
  Widget build(BuildContext context) {
    final failed = voice.failed;
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        margin: const EdgeInsets.only(top: 6, bottom: 2),
        padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
        decoration: BoxDecoration(
          color: bubbleGradient == null ? bubbleColor : null,
          gradient: bubbleGradient,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(20),
            topRight: Radius.circular(20),
            bottomLeft: Radius.circular(20),
            bottomRight: Radius.circular(6),
          ),
        ),
        child: SizedBox(
          width: voiceBubbleWidth(context),
          child: Row(
            children: [
              SizedBox(
                width: 40,
                height: 40,
                child: failed
                    ? IconButton(
                        padding: EdgeInsets.zero,
                        tooltip: 'Try again',
                        color: textColor,
                        icon: const Icon(Icons.refresh_rounded, size: 28),
                        onPressed: onRetry,
                      )
                    : Padding(
                        padding: const EdgeInsets.all(9),
                        child: CircularProgressIndicator(
                          value: voice.progress > 0.02 ? voice.progress : null,
                          strokeWidth: 2.5,
                          color: textColor,
                          backgroundColor: textColor.withValues(alpha: 0.25),
                        ),
                      ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      height: 28,
                      width: double.infinity,
                      child: CustomPaint(
                        painter: VoiceWaveformPainter(
                          bars: voice.recording.waveform,
                          progress: 0,
                          played: textColor,
                          unplayed: textColor.withValues(alpha: 0.4),
                          showThumb: false,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      failed
                          ? "Couldn't send. Tap to retry"
                          : voiceClock(voice.recording.duration.inMilliseconds),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: textColor.withValues(alpha: 0.75),
                      ),
                    ),
                  ],
                ),
              ),
              if (failed)
                IconButton(
                  tooltip: 'Discard',
                  color: textColor,
                  icon: const Icon(Icons.close_rounded),
                  onPressed: onDiscard,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Live bars while recording: the latest levels scroll in from the right.
class RecordingWaveform extends StatelessWidget {
  final ValueNotifier<List<double>> levels;
  final Color color;
  const RecordingWaveform({
    super.key,
    required this.levels,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<double>>(
      valueListenable: levels,
      builder: (context, values, _) => CustomPaint(
        size: const Size(double.infinity, 28),
        painter: _LiveBarsPainter(values, color),
      ),
    );
  }
}

class _LiveBarsPainter extends CustomPainter {
  final List<double> values;
  final Color color;
  _LiveBarsPainter(this.values, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    const slot = 5.0;
    final count = (size.width / slot).floor();
    final recent = values.length > count
        ? values.sublist(values.length - count)
        : values;
    final paint = Paint()
      ..color = color
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.6;
    final mid = size.height / 2;
    // Newest on the right.
    for (var i = 0; i < recent.length; i++) {
      final x = size.width - (recent.length - i) * slot + slot / 2;
      final h = math.max(3.0, size.height * recent[i]);
      canvas.drawLine(Offset(x, mid - h / 2), Offset(x, mid + h / 2), paint);
    }
  }

  @override
  bool shouldRepaint(_LiveBarsPainter old) => old.values != values;
}
