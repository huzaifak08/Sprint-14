import 'dart:async';
import 'package:call_native/call_native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/helpers/app_data.dart';
import 'package:digital_munshi/models/call_model.dart';
import 'package:digital_munshi/providers/call_provider/call_controller.dart';
import 'package:digital_munshi/services/calls/call_pushes.dart';
import 'package:digital_munshi/views/call_views/call_view.dart';
import 'package:digital_munshi/views/call_views/components/call_widgets.dart';

/// Mounted once around the whole app: opens the call screen when a call
/// starts or rings, closes it when the call is over, and takes the call
/// notifications' launches and buttons (show, answer, decline, hang up).
/// Leaving the call screen (back, or its minimise button) keeps the call
/// on: a bar above every screen shows it, and a tap brings the screen back.
class CallHost extends ConsumerStatefulWidget {
  final Widget child;
  const CallHost({super.key, required this.child});

  /// The signed-in home is up (set by openSignedInHome). Until then the
  /// splash may still replace every route, so the call screen waits.
  static final homeReady = ValueNotifier<bool>(false);

  @override
  ConsumerState<CallHost> createState() => _CallHostState();
}

class _CallHostState extends ConsumerState<CallHost> {
  static const _routeName = '/call';
  Route<void>? _route;

  /// The call screen was left while the call goes on: the bar shows.
  bool _minimised = false;
  StreamSubscription<Map<String, Object?>>? _native;

  @override
  void initState() {
    super.initState();
    CallHost.homeReady.addListener(_sync);
    _native = CallNative.events.listen(_onNative, onError: (_) {});
    CallNative.takeLaunchAction().then((a) {
      if (a != null) _onNative(a);
    });
  }

  @override
  void dispose() {
    CallHost.homeReady.removeListener(_sync);
    _native?.cancel();
    super.dispose();
  }

  CallController get _calls => ref.read(callControllerProvider.notifier);

  /// A call notification opened the app or had a button pressed.
  Future<void> _onNative(Map<String, Object?> e) async {
    final callId = e['callId'] as String?;
    switch (e['action']) {
      case 'show' || 'answer':
        final info = CallPushes.infoOf(e);
        if (info == null) return;
        final current = ref.read(callControllerProvider).info;
        if (current?.callId != info.callId) _calls.ring(info);
        final s = ref.read(callControllerProvider);
        if (e['action'] == 'answer' &&
            s is CallIncoming &&
            s.info.callId == info.callId) {
          // Without the microphone yet, the call screen asks first.
          if (await Permission.microphone.isGranted) await _calls.answer();
        }
      case 'decline':
        final s = ref.read(callControllerProvider);
        if (s is CallIncoming && s.info.callId == callId) {
          await _calls.decline();
        } else if (callId != null) {
          unawaited(
            ref.read(callSignalingProvider).decline(callId).catchError((_) {}),
          );
        }
      case 'phonecall':
        await _calls.phoneCallStarted();
      case 'hangup':
        if (ref.read(callControllerProvider).info?.callId == callId) {
          await _calls.hangUp();
        }
    }
  }

  void _sync() {
    final s = ref.read(callControllerProvider);
    if (s is CallIdle) {
      _closeScreen();
      _setMinimised(false);
    } else if (_minimised) {
      // Ended while minimised: come back only to offer "Call again".
      if (s is CallEnded && s.canCallAgain) _restore();
    } else if (CallHost.homeReady.value) {
      _open();
    }
  }

  void _setMinimised(bool v) {
    if (_minimised == v || !mounted) return;
    setState(() => _minimised = v);
  }

  /// The bar was tapped: back to the call screen.
  void _restore() {
    _setMinimised(false);
    if (CallHost.homeReady.value) _open();
  }

  void _open() {
    if (_route != null) return;
    final nav = AppData.shared.navigatorKey.currentState;
    if (nav == null) return;
    final route = MaterialPageRoute<void>(
      settings: const RouteSettings(name: _routeName),
      builder: (_) => const CallView(),
    );
    _route = route;
    nav.push(route).whenComplete(() {
      if (!identical(_route, route)) return;
      _route = null;
      // Left with back or the minimise button while the call goes on.
      final s = ref.read(callControllerProvider);
      if (s is! CallIdle && s is! CallEnded) _setMinimised(true);
    });
  }

  void _closeScreen() {
    final route = _route;
    _route = null;
    if (route == null) return;
    final nav = AppData.shared.navigatorKey.currentState;
    if (nav == null) return;
    if (route.isCurrent) {
      nav.pop();
    } else if (route.isActive) {
      nav.removeRoute(route);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<CallState>(callControllerProvider, (prev, next) {
      // Navigating during a build isn't allowed: after this frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _sync();
        if (next is CallEnded &&
            next.reason == CallEndReason.failed &&
            next.message != null &&
            prev is! CallEnded) {
          AppToast.error(next.message!);
        }
      });
    });
    if (!_minimised) return widget.child;
    final state = ref.watch(callControllerProvider);
    if (state is CallIdle) return widget.child;
    return Column(
      children: [
        _OngoingCallBar(state: state, onTap: _restore),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: widget.child,
          ),
        ),
      ],
    );
  }
}

/// "Ongoing call · 02:14" above every screen while the call is minimised.
class _OngoingCallBar extends StatelessWidget {
  final CallState state;
  final VoidCallback onTap;
  const _OngoingCallBar({required this.state, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final ended = state is CallEnded;
    const style = TextStyle(
      color: Colors.white,
      fontSize: 14,
      fontWeight: FontWeight.w600,
    );
    final name = switch (state) {
      CallOutgoing(:final peer) || CallEnded(:final peer) => peer.name,
      _ => state.info?.peer.name ?? '',
    };
    final Widget status = switch (state) {
      CallOutgoing(:final ringing) => Text(
        ringing ? 'Ringing…' : 'Calling…',
        style: style,
      ),
      CallIncoming() => const Text('Incoming call', style: style),
      CallConnecting() => const Text('Connecting…', style: style),
      CallActive(reconnecting: true) => const Text(
        'Reconnecting…',
        style: style,
      ),
      CallActive(:final startedAt) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Ongoing call · ', style: style),
          CallTimerText(since: startedAt, style: style),
        ],
      ),
      _ => const Text('Call ended', style: style),
    };
    final muted = state is CallActive && (state as CallActive).muted;
    return Material(
      color: ended ? Colors.grey.shade700 : callGreen,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, top + 6, 16, 8),
          child: Row(
            children: [
              const Icon(Icons.call_rounded, color: Colors.white, size: 18),
              const SizedBox(width: 10),
              status,
              if (name.isNotEmpty)
                Expanded(
                  child: Text(
                    '  $name',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style.copyWith(
                      fontWeight: FontWeight.w400,
                      color: Colors.white.withValues(alpha: 0.85),
                    ),
                  ),
                )
              else
                const Spacer(),
              if (muted)
                const Padding(
                  padding: EdgeInsets.only(left: 8),
                  child: Icon(Icons.mic_off_rounded, color: Colors.white, size: 18),
                ),
              const Padding(
                padding: EdgeInsets.only(left: 8),
                child: Icon(
                  Icons.open_in_full_rounded,
                  color: Colors.white,
                  size: 16,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
