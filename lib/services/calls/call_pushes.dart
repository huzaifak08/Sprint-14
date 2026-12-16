import 'dart:io';
import 'package:digital_munshi/helpers/call_constants.dart';
import 'package:digital_munshi/models/call_model.dart';
import 'package:digital_munshi/providers/app_provider_container.dart';
import 'package:digital_munshi/providers/call_provider/call_controller.dart';

/// Call pushes that reach the running app (in front, or in the background
/// with the app alive). Android only: iPhone has no calls yet.
abstract final class CallPushes {
  /// True when [data] was a call push (handled or ignored here).
  static bool handle(Map<String, dynamic> data) {
    final type = data['type'] as String?;
    if (!CallPushType.isCall(type)) return false;
    if (!Platform.isAndroid) return true;
    final calls = AppProviderContainer.instance.read(callControllerProvider.notifier);
    switch (type) {
      case CallPushType.ring:
        final info = infoOf(data);
        if (info != null) calls.ring(info);
      case CallPushType.stop:
        final callId = data['callId'] as String?;
        if (callId != null) calls.ringStopped(callId);
      case CallPushType.missed:
        break; // phase 3: the missed-call notification
    }
    return true;
  }

  /// The incoming call a ring push describes.
  static CallInfo? infoOf(Map<String, dynamic> data) {
    final callId = data['callId'] as String?;
    final chatId = data['chatId'] as String?;
    final callerId = data['callerId'] as String?;
    final until = int.tryParse('${data['ringUntil']}');
    if (callId == null || chatId == null || callerId == null || until == null) {
      return null;
    }
    return CallInfo(
      callId: callId,
      chatId: chatId,
      peer: CallPeer(uid: callerId, name: data['callerName'] as String? ?? ''),
      role: CallRole.callee,
      type: CallType.parse(data['callType']),
      ringUntil: DateTime.fromMillisecondsSinceEpoch(until),
    );
  }
}
