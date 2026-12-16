import 'dart:developer' as dev;
import 'dart:io';
import 'package:flutter/services.dart';

/// Android side of calls: the incoming call notification and its ringing,
/// the ongoing-call service, and the phone during a call. Every method does
/// nothing (or returns a safe default) elsewhere, or if Android refuses.
abstract final class CallNative {
  static const _methods = MethodChannel('call_native');
  static const _events = EventChannel('call_native/events');

  static Stream<Map<String, Object?>>? _stream;

  /// The app was opened for a call ({action: show | answer, callId, ...}),
  /// or a notification button was pressed ({action: decline | hangup,
  /// callId}). Only the app's own screen gets these.
  static Stream<Map<String, Object?>> get events => _stream ??= _events
      .receiveBroadcastStream()
      .map((e) => Map<String, Object?>.from(e as Map));

  static Future<T?> _call<T>(String method, [Object? args]) async {
    if (!Platform.isAndroid) return null;
    try {
      return await _methods.invokeMethod<T>(method, args);
    } catch (e) {
      dev.log('$method failed: $e', name: 'CallNative');
      return null;
    }
  }

  /// Rings: the call notification, full screen where allowed. [args]:
  /// callId, chatId, callerId, callerName, callType, ringUntil (ms), and
  /// functionsBase + idToken for its Decline button.
  static Future<void> showIncoming(Map<String, Object?> args) =>
      _call('showIncoming', args);

  /// Stops ringing for [callId] (its notification and the in-app ringtone).
  static Future<void> cancelIncoming(String callId) =>
      _call('cancelIncoming', {'callId': callId});

  /// Rings while the incoming call shows inside the app.
  static Future<void> ringInApp() => _call('ringInApp');

  /// Starts (or updates) the ongoing call notification and service.
  /// [since]: talking since, or null while it rings.
  static Future<bool> startOngoing({
    required String callId,
    required String name,
    required String status,
    DateTime? since,
    String? functionsBase,
    String? idToken,
  }) async =>
      await _call<bool>('startOngoing', {
        'callId': callId,
        'name': name,
        'status': status,
        'since': since?.millisecondsSinceEpoch ?? 0,
        'functionsBase': functionsBase,
        'idToken': idToken,
      }) ??
      false;

  static Future<void> stopOngoing() => _call('stopOngoing');

  /// Android 14+: may calls ring full screen over the lock screen?
  static Future<bool> canUseFullScreenIntent() async =>
      await _call<bool>('canUseFullScreenIntent') ?? true;

  static Future<void> openFullScreenIntentSettings() =>
      _call('openFullScreenIntentSettings');

  /// On a normal phone call (or another app's call) right now.
  static Future<bool> isOnPhoneCall() async =>
      await _call<bool>('isOnPhoneCall') ?? false;

  /// The phone during a call: [inCall] keeps the screen on, [proximity]
  /// turns it off at the ear, [onLockScreen] shows the app over the lock
  /// screen.
  static Future<void> updateDevice({
    required bool inCall,
    bool proximity = false,
    bool onLockScreen = false,
  }) => _call('updateDevice', {
    'inCall': inCall,
    'proximity': proximity,
    'onLockScreen': onLockScreen,
  });

  /// How the app was opened, if for a call (once).
  static Future<Map<String, Object?>?> takeLaunchAction() async {
    final m = await _call<Map<Object?, Object?>>('takeLaunchAction');
    return m == null ? null : Map<String, Object?>.from(m);
  }
}
