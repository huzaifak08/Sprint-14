import 'dart:developer' as dev;
import 'dart:io';
import 'package:call_native/call_native.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:digital_munshi/helpers/call_constants.dart';
import 'package:digital_munshi/models/call_model.dart';
import 'package:digital_munshi/providers/app_provider_container.dart';
import 'package:digital_munshi/providers/call_provider/call_controller.dart';
import 'package:digital_munshi/services/calls/call_ringer.dart';
import 'package:digital_munshi/services/calls/call_signaling.dart';
import 'package:digital_munshi/services/chat_notifications.dart';

/// Call pushes (Android; iPhone has no calls yet and ignores them):
///  - ring: the call screen (app in front, with the ringtone), or the call
///    notification, full screen over the lock screen where allowed;
///  - stop: the ring goes away (answered elsewhere, cancelled, missed);
///  - missed: the missed-call notification.
/// Someone already on a phone call answers "busy" without ringing.
abstract final class CallPushes {
  /// A push that reached the running app ([inFront]: on screen). True when
  /// it was a call push.
  static Future<bool> handle(
    Map<String, dynamic> data, {
    required bool inFront,
  }) async {
    final type = data['type'] as String?;
    if (!CallPushType.isCall(type)) return false;
    if (!Platform.isAndroid || FirebaseAuth.instance.currentUser == null) {
      return true;
    }
    final container = AppProviderContainer.instance;
    final calls = container.read(callControllerProvider.notifier);
    switch (type) {
      case CallPushType.ring:
        final info = infoOf(data);
        if (info == null || calls.busy) return true;
        if (await CallNative.isOnPhoneCall()) {
          await _busy(container.read(callSignalingProvider), info.callId);
          return true;
        }
        calls.ring(info);
        final ringing = container.read(callControllerProvider);
        if (ringing is! CallIncoming || ringing.info.callId != info.callId) {
          return true;
        }
        if (inFront) {
          await CallNative.ringInApp();
        } else {
          await showIncoming(info);
        }
        await _ringing(container.read(callSignalingProvider), info.callId);
      case CallPushType.stop:
        final callId = data['callId'] as String?;
        if (callId == null) return true;
        calls.ringStopped(callId);
        await CallNative.cancelIncoming(callId);
      case CallPushType.missed:
        await ChatNotifications.showMissedCall(data);
    }
    return true;
  }

  /// A call push with the app closed (its own isolate, Firebase started).
  static Future<bool> handleInBackground(Map<String, dynamic> data) async {
    final type = data['type'] as String?;
    if (!CallPushType.isCall(type)) return false;
    if (!Platform.isAndroid || FirebaseAuth.instance.currentUser == null) {
      return true;
    }
    switch (type) {
      case CallPushType.ring:
        final info = infoOf(data);
        if (info == null || !DateTime.now().isBefore(info.ringUntil)) break;
        if (await CallNative.isOnPhoneCall()) {
          await _busy(FirebaseCallSignaling(), info.callId);
        } else {
          await showIncoming(info);
          await _ringing(FirebaseCallSignaling(), info.callId);
        }
      case CallPushType.stop:
        final callId = data['callId'] as String?;
        if (callId != null) await CallNative.cancelIncoming(callId);
      case CallPushType.missed:
        await ChatNotifications.showMissedCall(data);
    }
    return true;
  }

  /// The call notification for [info], its Decline able to reach the
  /// server without the app.
  static Future<void> showIncoming(CallInfo info) async {
    final server = await CallServerAccess.current();
    await CallNative.showIncoming({
      'callId': info.callId,
      'chatId': info.chatId,
      'callerId': info.peer.uid,
      'callerName': info.peer.name,
      'callType': info.type.name,
      'ringUntil': info.ringUntil.millisecondsSinceEpoch,
      'functionsBase': server?.base,
      'idToken': server?.token,
    });
  }

  /// Tells the caller this phone is ringing. Best effort: without it they
  /// just keep seeing "Calling…".
  static Future<void> _ringing(CallSignaling signaling, String callId) async {
    try {
      await signaling.ringing(callId);
    } catch (e) {
      dev.log('Ringing not sent: $e', name: 'Calls');
    }
  }

  /// On a normal phone call: "busy" (like WhatsApp), without ringing.
  static Future<void> _busy(CallSignaling signaling, String callId) async {
    try {
      await signaling.decline(callId, busy: true);
    } catch (e) {
      dev.log('Busy not sent: $e', name: 'Calls');
    }
  }

  /// The incoming call a ring push (or a call notification) describes.
  static CallInfo? infoOf(Map<String, Object?> data) {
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
