import 'dart:async';
import 'package:flutter/material.dart';
import 'package:digital_munshi/components/app_sheet.dart';
import 'package:digital_munshi/models/call_model.dart';

const callGreen = Color(0xFF30D158);
const callRed = Color(0xFFFF453A);

/// "3:12" or "1:02:05".
String formatCallTime(Duration d) {
  final s = d.inSeconds.clamp(0, 1 << 31);
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final ss = (s % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
}

/// A round call button with its label underneath.
class CallButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final Color? color;
  final bool selected;
  final double size;

  const CallButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.color,
    this.selected = false,
    this.size = 64,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final filled = color != null;
    final bg = filled
        ? color!
        : selected
        ? theme.colorScheme.onSurface
        : theme.colorScheme.onSurface.withValues(alpha: 0.12);
    final fg = filled
        ? Colors.white
        : selected
        ? theme.colorScheme.surface
        : theme.colorScheme.onSurface;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          button: true,
          label: label,
          child: Material(
            color: bg,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onPressed,
              child: SizedBox(
                width: size,
                height: size,
                child: Icon(icon, color: fg, size: size * 0.44),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          label,
          style: TextStyle(
            fontSize: 13,
            color: theme.colorScheme.onSurface.withValues(alpha: 0.75),
          ),
        ),
      ],
    );
  }
}

/// Counts up from [since], once a second.
class CallTimerText extends StatefulWidget {
  final DateTime since;
  final TextStyle? style;
  const CallTimerText({super.key, required this.since, this.style});

  @override
  State<CallTimerText> createState() => _CallTimerTextState();
}

class _CallTimerTextState extends State<CallTimerText> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Text(formatCallTime(DateTime.now().difference(widget.since)), style: widget.style);
}

IconData audioRouteIcon(AudioRoute r) => switch (r) {
  AudioRoute.earpiece => Icons.phone_in_talk_rounded,
  AudioRoute.speaker => Icons.volume_up_rounded,
  AudioRoute.bluetooth => Icons.bluetooth_audio_rounded,
  AudioRoute.wired => Icons.headset_rounded,
};

String audioRouteLabel(AudioRoute r) => switch (r) {
  AudioRoute.earpiece => 'Phone',
  AudioRoute.speaker => 'Speaker',
  AudioRoute.bluetooth => 'Bluetooth',
  AudioRoute.wired => 'Headphones',
};

/// Picks where the sound goes (only offered when a headset is connected;
/// otherwise the button just toggles the speaker).
Future<AudioRoute?> showAudioRouteSheet(
  BuildContext context, {
  required List<AudioRoute> routes,
  required AudioRoute current,
}) => showAppSheet<AudioRoute>(
  context: context,
  builder: (ctx) => SafeArea(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final r in routes)
          ListTile(
            leading: Icon(audioRouteIcon(r)),
            title: Text(audioRouteLabel(r)),
            trailing: r == current ? const Icon(Icons.check_rounded) : null,
            onTap: () => Navigator.pop(ctx, r),
          ),
        const SizedBox(height: 8),
      ],
    ),
  ),
);
