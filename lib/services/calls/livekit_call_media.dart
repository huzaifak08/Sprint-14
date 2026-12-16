import 'dart:async';
import 'dart:developer' as dev;
import 'package:livekit_client/livekit_client.dart';
import 'package:digital_munshi/models/call_model.dart';
import 'package:digital_munshi/services/calls/call_media.dart';

/// [CallMedia] on LiveKit: the only file in the app that uses the LiveKit
/// SDK. One instance per call.
class LiveKitCallMedia implements CallMedia {
  Room? _room;
  EventsListener<RoomEvent>? _listener;
  StreamSubscription<List<MediaDevice>>? _devices;
  final _events = StreamController<CallMediaEvent>.broadcast();
  bool _leaving = false;

  List<MediaDevice> _outputs = const [];
  AudioRoute _route = AudioRoute.earpiece;

  @override
  Stream<CallMediaEvent> get events => _events.stream;

  void _emit(CallMediaEvent e) {
    if (!_events.isClosed) _events.add(e);
  }

  @override
  Future<void> join(CallJoin join) async {
    // A call starts on the earpiece, not LiveKit's default speaker.
    await AudioManager.instance.setSpeakerOutputPreferred(false);
    final room = Room(
      roomOptions: const RoomOptions(
        adaptiveStream: false,
        dynacast: false,
        defaultAudioCaptureOptions: AudioCaptureOptions(
          echoCancellation: true,
          noiseSuppression: true,
          autoGainControl: true,
        ),
      ),
    );
    _room = room;
    _listener = room.createListener()
      ..on<RoomReconnectingEvent>((_) => _emit(const MediaReconnecting()))
      ..on<RoomAttemptReconnectEvent>((_) => _emit(const MediaReconnecting()))
      ..on<RoomReconnectedEvent>((_) => _emit(const MediaReconnected()))
      ..on<RoomDisconnectedEvent>((e) {
        if (_leaving) return;
        _emit(MediaDisconnected(e.reason?.name ?? 'unknown'));
      });
    await room.connect(join.url, join.token);
    await room.localParticipant?.setMicrophoneEnabled(true);

    _devices = Hardware.instance.onDeviceChange.stream.listen(_onDevices);
    await _onDevices(await Hardware.instance.audioOutputs(), first: true);
  }

  static bool _isBluetooth(MediaDevice d) =>
      d.deviceId == 'bluetooth' || d.groupId == 'bluetooth';
  static bool _isWired(MediaDevice d) =>
      d.deviceId == 'wired-headset' || d.groupId == 'wired-headset';

  MediaDevice? _deviceFor(AudioRoute route) => switch (route) {
    AudioRoute.bluetooth => _outputs.where(_isBluetooth).firstOrNull,
    AudioRoute.wired => _outputs.where(_isWired).firstOrNull,
    AudioRoute.earpiece =>
      _outputs
          .where((d) => d.label.toLowerCase().contains('earpiece'))
          .firstOrNull,
    AudioRoute.speaker => null,
  };

  List<AudioRoute> get _routes => [
    if (_outputs.any(_isBluetooth)) AudioRoute.bluetooth,
    if (_outputs.any(_isWired)) AudioRoute.wired else AudioRoute.earpiece,
    AudioRoute.speaker,
  ];

  /// Headsets came or went: a new Bluetooth headset takes the call; a gone
  /// headset hands it back to the earpiece.
  Future<void> _onDevices(List<MediaDevice> all, {bool first = false}) async {
    final outputs = all.where((d) => d.kind == 'audiooutput').toList();
    final hadBluetooth = _outputs.any(_isBluetooth);
    _outputs = outputs;
    final routes = _routes;
    var next = _route;
    if (routes.contains(AudioRoute.bluetooth) && (first || !hadBluetooth)) {
      next = AudioRoute.bluetooth;
    } else if (!routes.contains(next)) {
      next = routes.contains(AudioRoute.wired)
          ? AudioRoute.wired
          : AudioRoute.earpiece;
    }
    if (next != _route || first) {
      try {
        await setRoute(next);
      } catch (e) {
        dev.log('Audio route not changed: $e', name: 'Calls');
      }
    }
    _emit(MediaRoutesChanged(routes, _route));
  }

  @override
  Future<void> setRoute(AudioRoute route) async {
    if (route == AudioRoute.speaker) {
      await AudioManager.instance.setSpeakerOutputPreferred(true, force: true);
    } else {
      await AudioManager.instance.setSpeakerOutputPreferred(false);
      final device = _deviceFor(route);
      if (device != null) await Hardware.instance.selectAudioOutput(device);
    }
    _route = route;
    _emit(MediaRoutesChanged(_routes, _route));
  }

  @override
  Future<void> setMuted(bool muted) async {
    await _room?.localParticipant?.setMicrophoneEnabled(!muted);
  }

  @override
  Future<void> leave() async {
    if (_leaving) return;
    _leaving = true;
    await _devices?.cancel();
    await _listener?.dispose();
    final room = _room;
    _room = null;
    try {
      await room?.disconnect();
    } catch (e) {
      dev.log('Room not left cleanly: $e', name: 'Calls');
    }
    await room?.dispose();
    await _events.close();
  }
}
