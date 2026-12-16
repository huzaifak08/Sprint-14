/// Call timings and names. The server keeps the same values in
/// functions/src/calls/constants.js; test/helpers/call_constants_test.dart
/// checks they match.
abstract final class CallTimings {
  /// How long a call rings before it's missed (the server decides; this is
  /// for the screens).
  static const ringTimeout = Duration(seconds: 30);

  /// The caller's phone gives the server this long past the ring to say
  /// "missed" before it stops the call itself.
  static const ringStopSlack = Duration(seconds: 3);

  /// "Reconnecting…" longer than this ends the call.
  static const reconnectGrace = Duration(seconds: 20);

  /// How long "Call ended" stays on screen before it closes.
  static const endedHold = Duration(seconds: 2);
}

/// Data pushes about calls (data only; the app shows them).
abstract final class CallPushType {
  static const ring = 'call.ring';
  static const stop = 'call.stop';
  static const missed = 'call.missed';

  static bool isCall(String? type) => type != null && type.startsWith('call.');
}

/// Where the call functions run (functions/index.js REGION).
abstract final class CallServer {
  static const region = 'us-central1';

  /// Base URL of the callable functions, for notification buttons that call
  /// the server without the app (functionsBase/declineCall).
  static String functionsBase(String projectId) =>
      'https://$region-$projectId.cloudfunctions.net';
}
