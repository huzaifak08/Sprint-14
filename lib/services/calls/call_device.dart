import 'dart:developer' as dev;
import 'dart:io';
import 'package:flutter/services.dart';

/// The phone itself during a call (Android; elsewhere it does nothing):
/// keeps the call screen awake, and turns the screen off when it's held to
/// the ear while the sound is on the earpiece.
abstract interface class CallDevice {
  /// [inCall]: a call is on. [nearEar]: turn the screen off by the
  /// proximity sensor (only while on the earpiece).
  Future<void> update({required bool inCall, bool nearEar = false});
}

class NativeCallDevice implements CallDevice {
  static const _channel = MethodChannel('digital_munshi/call_device');

  @override
  Future<void> update({required bool inCall, bool nearEar = false}) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('update', {
        'inCall': inCall,
        'proximity': inCall && nearEar,
      });
    } catch (e) {
      dev.log('Call device update failed: $e', name: 'Calls');
    }
  }
}
