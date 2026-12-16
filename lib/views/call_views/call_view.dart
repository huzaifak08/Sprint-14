import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:digital_munshi/models/call_model.dart';
import 'package:digital_munshi/providers/call_provider/call_controller.dart';
import 'package:digital_munshi/views/call_views/call_permissions.dart';
import 'package:digital_munshi/views/call_views/components/call_widgets.dart';
import 'package:digital_munshi/views/chat_views/components/chat_common.dart';

/// The call screen: calling, ringing, talking and how it ended, all from
/// [CallState]. Opened and closed by CallHost.
class CallView extends ConsumerWidget {
  const CallView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(callControllerProvider);
    final calls = ref.read(callControllerProvider.notifier);
    final peer = switch (state) {
      CallOutgoing(:final peer) || CallEnded(:final peer) => peer,
      _ => state.info?.peer,
    };
    if (peer == null) return const Scaffold();

    final live = state is! CallEnded && state is! CallIdle;
    return PopScope(
      // Back minimises a live call (CallHost shows the bar); on the ended
      // screen it closes the call.
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && state is CallEnded) calls.close();
      },
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          automaticallyImplyLeading: false,
          leading: live
              ? IconButton(
                  tooltip: 'Minimise',
                  icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
                  onPressed: () => Navigator.maybePop(context),
                )
              : null,
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
            // Full width, so everything sits in the middle (a Column is
            // only as wide as its widest child).
            child: SizedBox(
              width: double.infinity,
              child: Column(
                children: [
                  ChatAvatar(uid: peer.uid, size: 120),
                  const SizedBox(height: 20),
                  _PeerName(peer: peer),
                  const SizedBox(height: 8),
                  _Status(state: state),
                  const Spacer(),
                  _Controls(state: state, calls: calls),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PeerName extends ConsumerWidget {
  final CallPeer peer;
  const _PeerName({required this.peer});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = peer.name.isNotEmpty ? peer.name : chatNameOf(ref, peer.uid);
    return Text(
      name.isEmpty ? 'Call' : name,
      textAlign: TextAlign.center,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
    );
  }
}

class _Status extends StatelessWidget {
  final CallState state;
  const _Status({required this.state});

  static String endedText(CallEnded e) => switch (e.reason) {
    CallEndReason.completed =>
      e.duration > Duration.zero
          ? 'Call ended · ${formatCallTime(e.duration)}'
          : 'Call ended',
    CallEndReason.noAnswer => 'No answer',
    CallEndReason.declined => 'Declined',
    CallEndReason.busy => 'Busy on another call',
    CallEndReason.hungUp => 'Call ended',
    CallEndReason.missed => 'Missed call',
    CallEndReason.failed => e.message ?? "Couldn't connect",
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = TextStyle(
      fontSize: 16,
      color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
    );
    return switch (state) {
      CallOutgoing s => Text(s.statusText, style: style),
      CallIncoming() => Text('Incoming voice call', style: style),
      CallConnecting() => Text('Connecting…', style: style),
      CallActive(reconnecting: true) => Text('Reconnecting…', style: style),
      CallActive(:final startedAt) => CallTimerText(
        since: startedAt,
        style: style,
      ),
      CallEnded e => Text(
        endedText(e),
        style: style,
        textAlign: TextAlign.center,
      ),
      CallIdle() => const SizedBox.shrink(),
    };
  }
}

class _Controls extends StatelessWidget {
  final CallState state;
  final CallController calls;
  const _Controls({required this.state, required this.calls});

  @override
  Widget build(BuildContext context) {
    final hangUp = CallButton(
      icon: Icons.call_end_rounded,
      label: 'End',
      color: callRed,
      size: 72,
      onPressed: calls.hangUp,
    );
    return switch (state) {
      CallIncoming() => Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          CallButton(
            icon: Icons.call_end_rounded,
            label: 'Decline',
            color: callRed,
            size: 72,
            onPressed: calls.decline,
          ),
          CallButton(
            icon: Icons.call_rounded,
            label: 'Answer',
            color: callGreen,
            size: 72,
            onPressed: () async {
              if (await ensureCallPermissions(context)) {
                await calls.answer();
              } else {
                await calls.decline();
              }
            },
          ),
        ],
      ),
      CallActive s => Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          CallButton(
            icon: s.muted ? Icons.mic_off_rounded : Icons.mic_rounded,
            label: s.muted ? 'Unmute' : 'Mute',
            selected: s.muted,
            onPressed: calls.toggleMute,
          ),
          _RouteButton(state: s, calls: calls),
          hangUp,
        ],
      ),
      CallEnded e when e.canCallAgain => Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          CallButton(
            icon: Icons.close_rounded,
            label: 'Close',
            onPressed: calls.close,
          ),
          CallButton(
            icon: Icons.call_rounded,
            label: 'Call again',
            color: callGreen,
            size: 72,
            onPressed: calls.callAgain,
          ),
        ],
      ),
      CallEnded() => CallButton(
        icon: Icons.close_rounded,
        label: 'Close',
        onPressed: calls.close,
      ),
      CallOutgoing() || CallConnecting() => hangUp,
      CallIdle() => const SizedBox.shrink(),
    };
  }
}

/// Speaker on/off, or a picker once a headset is connected.
class _RouteButton extends StatelessWidget {
  final CallActive state;
  final CallController calls;
  const _RouteButton({required this.state, required this.calls});

  @override
  Widget build(BuildContext context) {
    final picker = state.routes.length > 2;
    if (!picker) {
      final on = state.route == AudioRoute.speaker;
      return CallButton(
        icon: Icons.volume_up_rounded,
        label: 'Speaker',
        selected: on,
        onPressed: () =>
            calls.setRoute(on ? state.routes.first : AudioRoute.speaker),
      );
    }
    return CallButton(
      icon: audioRouteIcon(state.route),
      label: audioRouteLabel(state.route),
      selected: state.route != AudioRoute.earpiece,
      onPressed: () async {
        final r = await showAudioRouteSheet(
          context,
          routes: state.routes,
          current: state.route,
        );
        if (r != null) await calls.setRoute(r);
      },
    );
  }
}
