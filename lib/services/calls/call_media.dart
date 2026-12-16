import 'package:digital_munshi/models/call_model.dart';

/// What happens to the call's media connection.
sealed class CallMediaEvent {
  const CallMediaEvent();
}

/// Lost the network; the media layer is trying again.
final class MediaReconnecting extends CallMediaEvent {
  const MediaReconnecting();
}

final class MediaReconnected extends CallMediaEvent {
  const MediaReconnected();
}

/// Dropped for good (not by [CallMedia.leave]).
final class MediaDisconnected extends CallMediaEvent {
  final String reason;
  const MediaDisconnected(this.reason);
}

/// Headsets came or went: what can be picked now, and what's in use.
final class MediaRoutesChanged extends CallMediaEvent {
  final List<AudioRoute> routes;
  final AudioRoute route;
  const MediaRoutesChanged(this.routes, this.route);
}

/// The call's sound: one room, this phone's microphone, the other person's
/// audio. The rest of the app talks to this, never to the media SDK, so
/// video, screen share and a drawing channel can be added here later.
abstract interface class CallMedia {
  /// Joins the room and publishes the microphone. Starts on the earpiece
  /// (or a headset when one is connected).
  Future<void> join(CallJoin join);

  /// Leaves the room and lets go of the audio. Safe to call more than once.
  Future<void> leave();

  Future<void> setMuted(bool muted);
  Future<void> setRoute(AudioRoute route);

  Stream<CallMediaEvent> get events;
}
