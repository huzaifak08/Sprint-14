import 'dart:async';
import 'dart:developer' as dev;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:digital_munshi/helpers/call_constants.dart';
import 'package:digital_munshi/models/call_model.dart';
import 'package:digital_munshi/services/calls/call_device.dart';
import 'package:digital_munshi/services/calls/call_media.dart';
import 'package:digital_munshi/services/calls/call_ringer.dart';
import 'package:digital_munshi/services/calls/call_signaling.dart';
import 'package:digital_munshi/services/calls/livekit_call_media.dart';

part 'call_controller.g.dart';

/// The call functions and calls/{callId}.
@Riverpod(keepAlive: true)
CallSignaling callSignaling(Ref ref) => FirebaseCallSignaling();

/// A fresh media connection for each call.
@Riverpod(keepAlive: true)
CallMedia Function() callMediaFactory(Ref ref) => LiveKitCallMedia.new;

@Riverpod(keepAlive: true)
CallDevice callDevice(Ref ref) => NativeCallDevice();

/// Ringing and the ongoing-call notification outside the app.
@Riverpod(keepAlive: true)
CallRinger callRinger(Ref ref) => NativeCallRinger();

/// The clock (tests move it).
@Riverpod(keepAlive: true)
DateTime Function() callClock(Ref ref) => DateTime.now;

/// The one call on this phone and everything it does. Screens only read
/// [CallState] and call these methods; every change of the call itself is
/// asked of the server, whose calls/{callId} doc has the last word.
@Riverpod(keepAlive: true)
class CallController extends _$CallController {
  CallMedia? _media;
  StreamSubscription<CallDoc?>? _doc;
  StreamSubscription<CallMediaEvent>? _mediaEvents;
  Timer? _ringTimer;
  Timer? _reconnectTimer;
  Timer? _closeTimer;

  /// Bumped for every new call and every teardown: work that finishes for an
  /// older call is dropped.
  int _gen = 0;

  // Read once in build: providers can't be read while this is disposed,
  // and teardown runs then too.
  late CallSignaling _signaling;
  late CallDevice _device;
  late CallRinger _ringer;
  late CallMedia Function() _newMedia;
  late DateTime Function() _clock;
  DateTime _now() => _clock();

  @override
  CallState build() {
    _signaling = ref.watch(callSignalingProvider);
    _device = ref.watch(callDeviceProvider);
    _ringer = ref.watch(callRingerProvider);
    _newMedia = ref.watch(callMediaFactoryProvider);
    _clock = ref.watch(callClockProvider);
    ref.onDispose(_teardown);
    return const CallIdle();
  }

  /// A call is on (or ringing) and holds this phone.
  bool get busy => state is! CallIdle && state is! CallEnded;

  // ------------------------------------------------------------ outgoing

  /// Calls [peer] in chat [chatId].
  Future<void> start(CallPeer peer, String chatId) async {
    if (busy) return;
    _teardown();
    final gen = _gen;
    state = CallOutgoing(peer: peer, chatId: chatId);

    final CallStartResult res;
    try {
      res = await _signaling.start(chatId, CallType.audio);
    } on CallRefused catch (e) {
      if (gen == _gen) _fail(peer, chatId, null, _startMessage(e.code));
      return;
    } catch (e) {
      dev.log('startCall failed: $e', name: 'Calls');
      if (gen == _gen) {
        _fail(peer, chatId, null, "Couldn't start the call. Check your connection.");
      }
      return;
    }

    // Hung up while the server was still answering.
    if (gen != _gen) {
      if (res.state == CallServerState.ringing) _quietly(_signaling.cancel(res.callId));
      // Crossed: the server put me in their call; leave it too.
      if (res.state == CallServerState.accepted) _quietly(_signaling.end(res.callId));
      return;
    }

    final crossed = res.state == CallServerState.accepted;
    final info = CallInfo(
      callId: res.callId,
      chatId: chatId,
      peer: peer,
      // Both called at once: I joined their call.
      role: crossed ? CallRole.callee : CallRole.caller,
      ringUntil: res.ringUntil,
    );
    if (res.state == CallServerState.busy || res.join == null) {
      _finish(info, CallEndReason.busy);
      return;
    }

    _watch(info);
    if (crossed) {
      state = CallConnecting(info);
      await _connect(info, res.join!, gen);
      return;
    }

    state = CallOutgoing(peer: peer, chatId: chatId, info: info, ringing: true);
    // In the room while it rings, so the sound starts the moment they answer.
    if (!await _joinMedia(info, res.join!, gen)) return;
    _quietly(_ringer.showOngoing(info));
    _ringTimer = Timer(_untilRingEnds(info) + CallTimings.ringStopSlack, () {
      // The server's timeout should have come by now: ask it to stop the
      // call; it decides missed or not.
      if (state is CallOutgoing && gen == _gen) {
        _quietly(_signaling.cancel(info.callId));
      }
    });
  }

  static String _startMessage(String code) => switch (code) {
    'chat-closed' => "You can't call in this chat any more.",
    'already-in-call' => "You're already in a call.",
    _ => "Couldn't start the call. Try again.",
  };

  /// From the ended screen: the same person again.
  Future<void> callAgain() async {
    final s = state;
    if (s is! CallEnded) return;
    await start(s.peer, s.chatId);
  }

  // ------------------------------------------------------------ incoming

  /// A ring push (or the call doc) says someone is calling.
  void ring(CallInfo info) {
    if (busy) {
      // The server keeps one call per person, so this is only a race
      // (e.g. a ring that was on its way): turn the other one away.
      if (state.info?.callId != info.callId) {
        _quietly(_signaling.decline(info.callId, busy: true));
      }
      return;
    }
    if (!_now().isBefore(info.ringUntil)) return;
    _teardown();
    final gen = _gen;
    state = CallIncoming(info);
    _syncDevice();
    _watch(info);
    _ringTimer = Timer(_untilRingEnds(info) + CallTimings.ringStopSlack, () {
      if (state is CallIncoming && gen == _gen) _close();
    });
  }

  /// The ring for [callId] stopped (answered elsewhere, cancelled, missed).
  void ringStopped(String callId) {
    final s = state;
    if (s is CallIncoming && s.info.callId == callId) _close();
  }

  Future<void> answer() async {
    final s = state;
    if (s is! CallIncoming) return;
    final gen = _gen;
    _quietly(_ringer.stopRinging(s.info.callId));
    state = CallConnecting(s.info);
    final CallJoin join;
    try {
      join = await _signaling.answer(s.info.callId);
    } on CallRefused catch (e) {
      // Answered on my other phone, or it already stopped ringing.
      if (gen == _gen) {
        e.code == 'already-answered'
            ? _close()
            : _finish(s.info, CallEndReason.missed);
      }
      return;
    } catch (e) {
      dev.log('answerCall failed: $e', name: 'Calls');
      if (gen == _gen) _fail(s.info.peer, s.info.chatId, s.info, "Couldn't answer. Check your connection.");
      return;
    }
    if (gen != _gen) return;
    await _connect(s.info, join, gen);
  }

  Future<void> decline() async {
    final s = state;
    if (s is! CallIncoming) return;
    _quietly(_signaling.decline(s.info.callId));
    _close();
  }

  // ------------------------------------------------------------ in call

  /// The red button, whatever the call is doing.
  Future<void> hangUp() async {
    switch (state) {
      case CallOutgoing(:final peer, :final chatId, :final info):
        if (info != null) _quietly(_signaling.cancel(info.callId));
        _finish(
          info ?? _placeholder(peer, chatId),
          CallEndReason.hungUp,
          hold: false,
        );
      case CallIncoming():
        await decline();
      case CallConnecting(:final info):
        _quietly(_signaling.end(info.callId));
        _finish(info, CallEndReason.hungUp, hold: false);
      case CallActive(:final info):
        _quietly(_signaling.end(info.callId));
        _finish(info, CallEndReason.completed, duration: _talkTime());
      case CallIdle() || CallEnded():
        break;
    }
  }

  Future<void> toggleMute() async {
    final s = state;
    if (s is! CallActive) return;
    final muted = !s.muted;
    state = s.copyWith(muted: muted);
    try {
      await _media?.setMuted(muted);
    } catch (e) {
      dev.log('Mute failed: $e', name: 'Calls');
      if (state is CallActive) state = (state as CallActive).copyWith(muted: !muted);
    }
  }

  Future<void> setRoute(AudioRoute route) async {
    final s = state;
    if (s is! CallActive) return;
    try {
      await _media?.setRoute(route);
    } catch (e) {
      dev.log('Audio route failed: $e', name: 'Calls');
    }
  }

  /// A normal phone call was answered during this one: this one ends.
  Future<void> phoneCallStarted() async {
    if (busy) await hangUp();
  }

  /// Signing out or deleting the account: the call ends first, while the
  /// server still knows who this is. No ended screen.
  Future<void> endBeforeSignOut() async {
    final s = state;
    final info = s.info;
    Future<void>? ending;
    if (info != null && info.callId.isNotEmpty) {
      ending = switch (s) {
        CallOutgoing() => _signaling.cancel(info.callId),
        CallIncoming() => _signaling.decline(info.callId),
        CallConnecting() || CallActive() => _signaling.end(info.callId),
        _ => null,
      };
    }
    if (s is! CallIdle) _close();
    if (ending == null) return;
    try {
      await ending.timeout(const Duration(seconds: 5));
    } catch (e) {
      dev.log('Ending the call before signing out: $e', name: 'Calls');
    }
  }

  /// Leaves the ended screen.
  void close() {
    if (state is CallEnded) _close();
  }

  // ------------------------------------------------------------ internals

  Duration _untilRingEnds(CallInfo info) {
    final left = info.ringUntil.difference(_now());
    return left.isNegative ? Duration.zero : left;
  }

  Duration _talkTime() {
    final s = state;
    return s is CallActive ? _now().difference(s.startedAt) : Duration.zero;
  }

  CallInfo _placeholder(CallPeer peer, String chatId) => CallInfo(
    callId: '',
    chatId: chatId,
    peer: peer,
    role: CallRole.caller,
    ringUntil: _now(),
  );

  void _watch(CallInfo info) {
    final gen = _gen;
    _doc?.cancel();
    _doc = _signaling
        .watch(info.callId)
        .listen(
          (doc) {
            if (gen == _gen && doc != null) _onDoc(doc);
          },
          onError: (Object e) => dev.log('Call doc: $e', name: 'Calls'),
        );
  }

  /// The server moved the call on.
  void _onDoc(CallDoc doc) {
    final s = state;
    final info = s.info;
    if (info == null || info.callId != doc.id) return;

    if (doc.state == CallServerState.ringing) {
      if (s is CallOutgoing && doc.ringingAt != null && !s.delivered) {
        state = CallOutgoing(
          peer: s.peer,
          chatId: s.chatId,
          info: s.info,
          ringing: s.ringing,
          delivered: true,
        );
      }
      return;
    }
    if (doc.state == CallServerState.accepted) {
      if (s is CallOutgoing && s.ringing) {
        final since = doc.acceptedAt ?? _now();
        state = CallActive(info: info, startedAt: since, route: _route, routes: _routes);
        _quietly(_ringer.showOngoing(info, since: since));
        _syncDevice();
      } else if (s is CallIncoming) {
        _close(); // answered on my other phone
      }
      return;
    }
    if (!doc.state.isFinal) return;

    if (s is CallIncoming) {
      _close(); // it stopped ringing: the missed-call notification says so
      return;
    }
    final duration = doc.durationMs > 0
        ? Duration(milliseconds: doc.durationMs)
        : _talkTime();
    final reason = switch (doc.state) {
      CallServerState.ended => CallEndReason.completed,
      CallServerState.declined => info.isCaller ? CallEndReason.declined : CallEndReason.hungUp,
      CallServerState.busy => CallEndReason.busy,
      CallServerState.missed => info.isCaller ? CallEndReason.noAnswer : CallEndReason.missed,
      CallServerState.cancelled => info.isCaller ? CallEndReason.hungUp : CallEndReason.missed,
      _ => CallEndReason.failed,
    };
    _finish(info, reason, duration: duration);
  }

  AudioRoute _route = AudioRoute.earpiece;
  List<AudioRoute> _routes = const [AudioRoute.earpiece, AudioRoute.speaker];

  /// Joins the room. False (and the call is over) when it can't.
  Future<bool> _joinMedia(CallInfo info, CallJoin join, int gen) async {
    final media = _newMedia();
    _media = media;
    _mediaEvents = media.events.listen((e) {
      if (gen == _gen) _onMedia(e);
    });
    try {
      await media.join(join);
    } catch (e) {
      dev.log('Joining the call failed: $e', name: 'Calls');
      if (gen != _gen) return false;
      _quietly(_signaling.end(info.callId));
      _fail(info.peer, info.chatId, info, "Couldn't connect the call.");
      return false;
    }
    if (gen != _gen) return false;
    _syncDevice();
    return true;
  }

  Future<void> _connect(CallInfo info, CallJoin join, int gen) async {
    if (!await _joinMedia(info, join, gen)) return;
    final since = _now();
    state = CallActive(info: info, startedAt: since, route: _route, routes: _routes);
    _quietly(_ringer.showOngoing(info, since: since));
    _syncDevice();
  }

  void _onMedia(CallMediaEvent e) {
    switch (e) {
      case MediaRoutesChanged(:final routes, :final route):
        _routes = routes;
        _route = route;
        final s = state;
        if (s is CallActive) state = s.copyWith(route: route, routes: routes);
        _syncDevice();
      case MediaReconnecting():
        final s = state;
        if (s is! CallActive || s.reconnecting) return;
        state = s.copyWith(reconnecting: true);
        final gen = _gen;
        _reconnectTimer?.cancel();
        _reconnectTimer = Timer(CallTimings.reconnectGrace, () {
          final now = state;
          if (gen != _gen || now is! CallActive || !now.reconnecting) return;
          _quietly(_signaling.end(now.info.callId));
          _fail(now.info.peer, now.info.chatId, now.info, 'Connection lost.',
              duration: _talkTime());
        });
      case MediaReconnected():
        _reconnectTimer?.cancel();
        final s = state;
        if (s is CallActive) state = s.copyWith(reconnecting: false);
      case MediaDisconnected():
        final s = state;
        final info = s.info;
        if (info == null) return;
        // The room closed: the other person hung up (the call doc usually
        // says so first), or we were dropped.
        _quietly(_signaling.end(info.callId));
        _finish(info, s is CallActive ? CallEndReason.completed : CallEndReason.failed,
            duration: _talkTime());
    }
  }

  void _syncDevice() {
    final s = state;
    final inCall = s is CallActive || (s is CallOutgoing && s.ringing) || s is CallConnecting;
    _quietly(_device.update(
      inCall: inCall,
      nearEar: _route == AudioRoute.earpiece,
      onLockScreen: inCall || s is CallIncoming,
    ));
  }

  void _fail(CallPeer peer, String chatId, CallInfo? info, String message, {Duration duration = Duration.zero}) {
    _teardown();
    state = CallEnded(
      peer: peer,
      chatId: chatId,
      info: info,
      reason: CallEndReason.failed,
      duration: duration,
      message: message,
    );
  }

  /// Ends the call on this phone and shows how it ended. [hold]: the ended
  /// screen closes by itself after a moment unless it offers Call again.
  void _finish(CallInfo info, CallEndReason reason, {Duration duration = Duration.zero, bool hold = true}) {
    _teardown();
    final ended = CallEnded(
      peer: info.peer,
      chatId: info.chatId,
      info: info.callId.isEmpty ? null : info,
      reason: reason,
      duration: duration,
    );
    if (!hold) {
      state = const CallIdle();
      return;
    }
    state = ended;
    if (!ended.canCallAgain) {
      final gen = _gen;
      _closeTimer = Timer(CallTimings.endedHold, () {
        if (gen == _gen && state is CallEnded) _close();
      });
    }
  }

  void _close() {
    _teardown();
    state = const CallIdle();
  }

  /// Lets go of everything the call holds: room, listeners, timers, the
  /// screen-awake and proximity locks. Every way out of a call comes here.
  void _teardown() {
    _gen++;
    // An incoming call that never got answered stops ringing. (While being
    // disposed the state may no longer be readable.)
    CallState? s;
    try {
      s = state;
    } catch (_) {}
    if (s is CallIncoming) _quietly(_ringer.stopRinging(s.info.callId));
    _ringTimer?.cancel();
    _reconnectTimer?.cancel();
    _closeTimer?.cancel();
    _ringTimer = _reconnectTimer = _closeTimer = null;
    _doc?.cancel();
    _doc = null;
    _mediaEvents?.cancel();
    _mediaEvents = null;
    final media = _media;
    _media = null;
    if (media != null) _quietly(media.leave());
    _route = AudioRoute.earpiece;
    _routes = const [AudioRoute.earpiece, AudioRoute.speaker];
    _quietly(_ringer.hideOngoing());
    _quietly(_device.update(inCall: false));
  }

  /// Fire and forget, logging failures (the server or the sweep settles the
  /// call either way).
  static void _quietly(Future<void> f) {
    f.catchError((Object e) => dev.log('Call follow-up failed: $e', name: 'Calls'));
  }
}
