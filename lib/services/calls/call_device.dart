import 'package:call_native/call_native.dart';

/// The phone itself during a call (Android; elsewhere it does nothing):
/// keeps the call screen awake, turns the screen off at the ear while the
/// sound is on the earpiece, and shows the call over the lock screen.
abstract interface class CallDevice {
  /// [inCall]: a call is on. [nearEar]: proximity screen-off (earpiece
  /// only). [onLockScreen]: a call is ringing or on, so it shows over the
  /// lock screen.
  Future<void> update({
    required bool inCall,
    bool nearEar = false,
    bool onLockScreen = false,
  });
}

class NativeCallDevice implements CallDevice {
  @override
  Future<void> update({
    required bool inCall,
    bool nearEar = false,
    bool onLockScreen = false,
  }) => CallNative.updateDevice(
    inCall: inCall,
    proximity: inCall && nearEar,
    onLockScreen: onLockScreen,
  );
}
