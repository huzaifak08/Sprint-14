import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/helpers/app_data.dart';
import 'package:digital_munshi/models/call_model.dart';
import 'package:digital_munshi/providers/call_provider/call_controller.dart';
import 'package:digital_munshi/views/call_views/call_view.dart';

/// Mounted once around the whole app: opens the call screen when a call
/// starts or rings, and closes it when the call is over.
class CallHost extends ConsumerStatefulWidget {
  final Widget child;
  const CallHost({super.key, required this.child});

  @override
  ConsumerState<CallHost> createState() => _CallHostState();
}

class _CallHostState extends ConsumerState<CallHost> {
  static const _routeName = '/call';
  Route<void>? _route;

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
        if (next is CallIdle) {
          _closeScreen();
        } else {
          _open();
        }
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
