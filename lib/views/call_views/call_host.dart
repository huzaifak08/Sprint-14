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

/// Mounted once around the whole app: opens the call screen when a call
/// starts or rings, closes it when the call is over, and takes the call
/// notifications' launches and buttons (show, answer, decline, hang up).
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
    } else if (CallHost.homeReady.value) {
      _open();
    }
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
      if (identical(_route, route)) _route = null;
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
    return widget.child;
  }
}
