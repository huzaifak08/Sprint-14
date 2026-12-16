import 'package:call_native/call_native.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:digital_munshi/helpers/call_constants.dart';
import 'package:digital_munshi/models/call_model.dart';

/// The call's presence outside the app: the ringing incoming call, and the
/// ongoing call notification (a foreground service, so the call keeps going
/// with the screen off or the app in the background).
abstract interface class CallRinger {
  /// Stops ringing for [callId] (notification and in-app ringtone).
  Future<void> stopRinging(String callId);

  /// Shows (or updates) the ongoing call; [since] once it's answered.
  Future<void> showOngoing(CallInfo info, {DateTime? since});

  Future<void> hideOngoing();
}

class NativeCallRinger implements CallRinger {
  @override
  Future<void> stopRinging(String callId) => CallNative.cancelIncoming(callId);

  @override
  Future<void> showOngoing(CallInfo info, {DateTime? since}) async {
    final server = await CallServerAccess.current();
    await CallNative.startOngoing(
      callId: info.callId,
      name: info.peer.name,
      status: since == null ? 'Calling…' : 'Ongoing voice call',
      since: since,
      functionsBase: server?.base,
      idToken: server?.token,
    );
  }

  @override
  Future<void> hideOngoing() => CallNative.stopOngoing();
}

/// What a notification button needs to reach the call functions without
/// the app: their address and the user's ID token (valid an hour).
abstract final class CallServerAccess {
  static Future<({String base, String token})?> current() async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      final token = await user?.getIdToken();
      if (token == null) return null;
      return (
        base: CallServer.functionsBase(Firebase.app().options.projectId),
        token: token,
      );
    } catch (_) {
      return null;
    }
  }
}
