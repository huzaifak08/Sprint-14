import 'dart:async';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:digital_munshi/helpers/call_constants.dart';
import 'package:digital_munshi/models/call_model.dart';
import 'package:digital_munshi/providers/call_provider/call_controller.dart';
import 'package:digital_munshi/services/calls/call_device.dart';
import 'package:digital_munshi/services/calls/call_media.dart';
import 'package:digital_munshi/services/calls/call_ringer.dart';
import 'package:digital_munshi/services/calls/call_signaling.dart';

const _join = CallJoin(url: 'wss://x', token: 't');
const _sara = CallPeer(uid: 'sara', name: 'Sara');

class FakeSignaling implements CallSignaling {
  final calls = <String>[];
  final docs = <String, StreamController<CallDoc?>>{};
  CallStartResult Function()? onStart;
  Object? answerError;
  Completer<void>? startGate;

  @override
  Future<CallStartResult> start(String chatId, CallType type) async {
    calls.add('start $chatId');
    if (startGate != null) await startGate!.future;
    return onStart!();
  }

  @override
  Future<CallJoin> answer(String callId) async {
    calls.add('answer $callId');
    if (answerError != null) throw answerError!;
    return _join;
  }

  @override
  Future<void> decline(String callId, {bool busy = false}) async =>
      calls.add('decline $callId${busy ? ' busy' : ''}');

  @override
  Future<void> ringing(String callId) async => calls.add('ringing $callId');

  @override
  Future<void> cancel(String callId) async => calls.add('cancel $callId');

  @override
  Future<void> end(String callId) async => calls.add('end $callId');

  @override
  Stream<CallDoc?> watch(String callId) =>
      (docs[callId] ??= StreamController<CallDoc?>.broadcast()).stream;

  void push(
    String callId,
    CallServerState state, {
    DateTime? acceptedAt,
    DateTime? ringingAt,
    int durationMs = 0,
  }) {
    docs[callId]!.add(CallDoc(
      id: callId,
      chatId: 'a_sara',
      callerId: 'me',
      calleeId: 'sara',
      state: state,
      acceptedAt: acceptedAt,
      ringingAt: ringingAt,
      durationMs: durationMs,
    ));
  }
}

class FakeMedia implements CallMedia {
  final log = <String>[];
  final _events = StreamController<CallMediaEvent>.broadcast();
  Object? joinError;

  @override
  Stream<CallMediaEvent> get events => _events.stream;
  void emit(CallMediaEvent e) => _events.add(e);

  @override
  Future<void> join(CallJoin join) async {
    log.add('join');
    if (joinError != null) throw joinError!;
  }

  @override
  Future<void> leave() async => log.add('leave');

  @override
  Future<void> setMuted(bool muted) async => log.add('muted $muted');

  @override
  Future<void> setRoute(AudioRoute route) async => log.add('route ${route.name}');
}

class FakeDevice implements CallDevice {
  final log = <String>[];
  bool lockScreen = false;
  @override
  Future<void> update({
    required bool inCall,
    bool nearEar = false,
    bool onLockScreen = false,
  }) async {
    lockScreen = onLockScreen;
    log.add('$inCall/$nearEar');
  }
}

class FakeRinger implements CallRinger {
  final log = <String>[];
  @override
  Future<void> stopRinging(String callId) async => log.add('stop $callId');
  @override
  Future<void> showOngoing(CallInfo info, {DateTime? since}) async =>
      log.add('ongoing ${info.callId}${since == null ? ' ringing' : ' talking'}');
  @override
  Future<void> hideOngoing() async => log.add('hide');
}

void main() {
  late FakeSignaling signaling;
  late FakeMedia media;
  late FakeDevice device;
  late FakeRinger ringer;
  late ProviderContainer container;
  late DateTime now;

  CallController calls() => container.read(callControllerProvider.notifier);
  CallState state() => container.read(callControllerProvider);

  void setUpAll(FakeAsync async) {
    now = DateTime(2026, 12, 16, 12);
    signaling = FakeSignaling();
    media = FakeMedia();
    device = FakeDevice();
    ringer = FakeRinger();
    container = ProviderContainer(
      overrides: [
        callSignalingProvider.overrideWithValue(signaling),
        callMediaFactoryProvider.overrideWithValue(() => media),
        callDeviceProvider.overrideWithValue(device),
        callRingerProvider.overrideWithValue(ringer),
        callClockProvider.overrideWithValue(
          () => now.add(async.elapsed),
        ),
      ],
    );
    container.listen(callControllerProvider, (_, _) {});
  }

  CallStartResult ringing([String id = 'c1']) => CallStartResult(
    callId: id,
    state: CallServerState.ringing,
    ringUntil: now.add(CallTimings.ringTimeout),
    join: _join,
  );

  CallInfo incoming([String id = 'c9']) => CallInfo(
    callId: id,
    chatId: 'a_sara',
    peer: _sara,
    role: CallRole.callee,
    ringUntil: now.add(CallTimings.ringTimeout),
  );

  void run(void Function(FakeAsync async) body) => fakeAsync((async) {
    setUpAll(async);
    body(async);
    container.dispose();
  });

  group('outgoing', () {
    test('rings, then the answer makes it active; hang up ends it', () => run((async) {
      signaling.onStart = ringing;
      calls().start(_sara, 'a_sara');
      expect(state(), isA<CallOutgoing>().having((s) => s.ringing, 'ringing', false));
      async.flushMicrotasks();
      expect(state(), isA<CallOutgoing>().having((s) => s.ringing, 'ringing', true));
      expect(media.log, ['join'], reason: 'in the room while it rings');

      async.elapse(const Duration(seconds: 5));
      signaling.push('c1', CallServerState.accepted, acceptedAt: now.add(const Duration(seconds: 5)));
      async.flushMicrotasks();
      final active = state() as CallActive;
      expect(active.info.callId, 'c1');
      expect(active.route, AudioRoute.earpiece);
      expect(device.log.last, 'true/true', reason: 'screen awake, proximity on the earpiece');

      async.elapse(const Duration(seconds: 70));
      calls().hangUp();
      async.flushMicrotasks();
      expect(signaling.calls, contains('end c1'));
      expect(media.log, contains('leave'));
      final ended = state() as CallEnded;
      expect(ended.reason, CallEndReason.completed);
      expect(ended.duration, const Duration(seconds: 70));
      expect(ended.canCallAgain, isFalse);
      async.elapse(CallTimings.endedHold);
      expect(state(), isA<CallIdle>());
      expect(device.log.last, 'false/false');
    }));

    test('no answer: the server says missed; Call again starts a new call', () => run((async) {
      signaling.onStart = ringing;
      calls().start(_sara, 'a_sara');
      async.flushMicrotasks();
      async.elapse(CallTimings.ringTimeout);
      signaling.push('c1', CallServerState.missed);
      async.flushMicrotasks();
      final ended = state() as CallEnded;
      expect(ended.reason, CallEndReason.noAnswer);
      expect(ended.canCallAgain, isTrue);
      async.elapse(const Duration(minutes: 1));
      expect(state(), isA<CallEnded>(), reason: 'waits for Call again or Close');

      signaling.onStart = () => ringing('c2');
      calls().callAgain();
      async.flushMicrotasks();
      expect((state() as CallOutgoing).info!.callId, 'c2');
    }));

    test('declined and busy wait for the user; Close goes idle', () => run((async) {
      signaling.onStart = ringing;
      calls().start(_sara, 'a_sara');
      async.flushMicrotasks();
      signaling.push('c1', CallServerState.declined);
      async.flushMicrotasks();
      expect((state() as CallEnded).reason, CallEndReason.declined);
      calls().close();
      expect(state(), isA<CallIdle>());

      signaling.onStart = () => CallStartResult(
        callId: 'c3',
        state: CallServerState.busy,
        ringUntil: now,
      );
      calls().start(_sara, 'a_sara');
      async.flushMicrotasks();
      final ended = state() as CallEnded;
      expect(ended.reason, CallEndReason.busy);
      expect(ended.canCallAgain, isTrue);
    }));

    test('the server never answers the ring: the phone asks it to stop', () => run((async) {
      signaling.onStart = ringing;
      calls().start(_sara, 'a_sara');
      async.flushMicrotasks();
      async.elapse(CallTimings.ringTimeout);
      expect(signaling.calls, isNot(contains('cancel c1')));
      async.elapse(CallTimings.ringStopSlack);
      expect(signaling.calls, contains('cancel c1'));
    }));

    test('hanging up while ringing cancels; before the server answers too', () => run((async) {
      signaling.onStart = ringing;
      calls().start(_sara, 'a_sara');
      async.flushMicrotasks();
      calls().hangUp();
      async.flushMicrotasks();
      expect(signaling.calls, contains('cancel c1'));
      expect(state(), isA<CallIdle>());

      signaling.startGate = Completer();
      signaling.onStart = () => ringing('c2');
      calls().start(_sara, 'a_sara');
      calls().hangUp();
      expect(state(), isA<CallIdle>());
      signaling.startGate!.complete();
      async.flushMicrotasks();
      expect(signaling.calls, contains('cancel c2'), reason: 'the late call is stopped');
      expect(state(), isA<CallIdle>());
    }));

    test('both calling at once: joined their call, straight to talking', () => run((async) {
      signaling.onStart = () => CallStartResult(
        callId: 'c5',
        state: CallServerState.accepted,
        ringUntil: now,
        join: _join,
      );
      calls().start(_sara, 'a_sara');
      async.flushMicrotasks();
      final active = state() as CallActive;
      expect(active.info.callId, 'c5');
      expect(active.info.role, CallRole.callee);
    }));

    test('refusals and failures end with a message', () => run((async) {
      signaling.onStart = () => throw const CallRefused('chat-closed');
      calls().start(_sara, 'a_sara');
      async.flushMicrotasks();
      final ended = state() as CallEnded;
      expect(ended.reason, CallEndReason.failed);
      expect(ended.message, contains("can't call"));

      signaling.onStart = ringing;
      media.joinError = Exception('no network');
      calls().start(_sara, 'a_sara');
      async.flushMicrotasks();
      expect((state() as CallEnded).message, "Couldn't connect the call.");
      expect(signaling.calls, contains('end c1'));
    }));

    test('one call at a time', () => run((async) {
      signaling.onStart = ringing;
      calls().start(_sara, 'a_sara');
      async.flushMicrotasks();
      expect(calls().busy, isTrue);
      calls().start(const CallPeer(uid: 'ali'), 'a_ali');
      async.flushMicrotasks();
      expect(signaling.calls.where((c) => c.startsWith('start')).length, 1);
    }));
  });

  group('incoming', () {
    test('answer joins the room and talks', () => run((async) {
      calls().ring(incoming());
      expect(state(), isA<CallIncoming>());
      calls().answer();
      expect(state(), isA<CallConnecting>());
      async.flushMicrotasks();
      expect(signaling.calls, ['answer c9']);
      expect(media.log, ['join']);
      expect(state(), isA<CallActive>());
    }));

    test('decline tells the server and closes', () => run((async) {
      calls().ring(incoming());
      calls().decline();
      async.flushMicrotasks();
      expect(signaling.calls, ['decline c9']);
      expect(state(), isA<CallIdle>());
    }));

    test('the caller stops, or another phone answers: the ring goes away', () => run((async) {
      calls().ring(incoming());
      async.flushMicrotasks();
      signaling.push('c9', CallServerState.cancelled);
      async.flushMicrotasks();
      expect(state(), isA<CallIdle>());

      calls().ring(incoming('c10'));
      async.flushMicrotasks();
      signaling.push('c10', CallServerState.accepted);
      async.flushMicrotasks();
      expect(state(), isA<CallIdle>());

      calls().ring(incoming('c11'));
      calls().ringStopped('other');
      expect(state(), isA<CallIncoming>());
      calls().ringStopped('c11');
      expect(state(), isA<CallIdle>());
    }));

    test('it stops ringing on its own after the ring', () => run((async) {
      calls().ring(incoming());
      async.elapse(CallTimings.ringTimeout + CallTimings.ringStopSlack);
      expect(state(), isA<CallIdle>());
    }));

    test('answered too late, or already answered elsewhere', () => run((async) {
      signaling.answerError = const CallRefused('already-answered');
      calls().ring(incoming());
      calls().answer();
      async.flushMicrotasks();
      expect(state(), isA<CallIdle>());

      signaling.answerError = const CallRefused('call-missed');
      calls().ring(incoming('c12'));
      calls().answer();
      async.flushMicrotasks();
      expect((state() as CallEnded).reason, CallEndReason.missed);
    }));

    test('a ring while busy, or already over, is ignored', () => run((async) {
      signaling.onStart = ringing;
      calls().start(_sara, 'a_sara');
      async.flushMicrotasks();
      calls().ring(incoming());
      expect(state(), isA<CallOutgoing>());
      calls().hangUp();
      async.flushMicrotasks();
      calls().ring(CallInfo(
        callId: 'old',
        chatId: 'a_sara',
        peer: _sara,
        role: CallRole.callee,
        ringUntil: now.subtract(const Duration(seconds: 1)),
      ));
      expect(state(), isA<CallIdle>());
    }));
  });

  group('in a call', () {
    void talking(FakeAsync async) {
      calls().ring(incoming());
      calls().answer();
      async.flushMicrotasks();
    }

    test('mute, speaker and headsets', () => run((async) {
      talking(async);
      calls().toggleMute();
      async.flushMicrotasks();
      expect((state() as CallActive).muted, isTrue);
      expect(media.log, contains('muted true'));

      calls().setRoute(AudioRoute.speaker);
      async.flushMicrotasks();
      expect(media.log, contains('route speaker'));
      media.emit(const MediaRoutesChanged(
        [AudioRoute.bluetooth, AudioRoute.earpiece, AudioRoute.speaker],
        AudioRoute.bluetooth,
      ));
      async.flushMicrotasks();
      final s = state() as CallActive;
      expect(s.route, AudioRoute.bluetooth);
      expect(s.routes, hasLength(3));
      expect(device.log.last, 'true/false', reason: 'no proximity off the earpiece');
    }));

    test('reconnecting: shown, and back; too long ends the call', () => run((async) {
      talking(async);
      media.emit(const MediaReconnecting());
      async.flushMicrotasks();
      expect((state() as CallActive).reconnecting, isTrue);
      media.emit(const MediaReconnected());
      async.flushMicrotasks();
      expect((state() as CallActive).reconnecting, isFalse);

      media.emit(const MediaReconnecting());
      async.flushMicrotasks();
      async.elapse(CallTimings.reconnectGrace);
      final ended = state() as CallEnded;
      expect(ended.reason, CallEndReason.failed);
      expect(ended.message, 'Connection lost.');
      expect(signaling.calls, contains('end c9'));
      expect(media.log, contains('leave'));
    }));

    test('the other person hangs up: the server says ended, with its duration', () => run((async) {
      talking(async);
      signaling.push('c9', CallServerState.ended, durationMs: 42000);
      async.flushMicrotasks();
      final ended = state() as CallEnded;
      expect(ended.reason, CallEndReason.completed);
      expect(ended.duration, const Duration(seconds: 42));
      expect(media.log, contains('leave'));
    }));

    test('the room drops for good: the call ends', () => run((async) {
      talking(async);
      media.emit(const MediaDisconnected('roomDeleted'));
      async.flushMicrotasks();
      expect(state(), isA<CallEnded>());
      expect(signaling.calls, contains('end c9'));
    }));

    test('disposing lets go of everything', () => run((async) {
      talking(async);
      container.dispose();
      async.flushMicrotasks();
      expect(media.log, contains('leave'));
      expect(device.log.last, 'false/false');
      container = ProviderContainer(); // run() disposes this one
    }));
  });

  group('outside the app', () {
    test('answering stops the ring; talking shows the ongoing call', () => run((async) {
      calls().ring(incoming());
      expect(device.lockScreen, isTrue, reason: 'rings over the lock screen');
      calls().answer();
      async.flushMicrotasks();
      expect(ringer.log, ['hide', 'stop c9', 'ongoing c9 talking']);
      calls().hangUp();
      async.flushMicrotasks();
      expect(ringer.log.last, 'hide');
      expect(device.lockScreen, isFalse);
    }));

    test('a ring that ends unanswered stops ringing', () => run((async) {
      calls().ring(incoming());
      calls().decline();
      expect(ringer.log, contains('stop c9'));
      ringer.log.clear();
      calls().ring(incoming('c20'));
      calls().ringStopped('c20');
      expect(ringer.log, contains('stop c20'));
      ringer.log.clear();
      calls().ring(incoming('c21'));
      async.elapse(CallTimings.ringTimeout + CallTimings.ringStopSlack);
      expect(ringer.log, contains('stop c21'));
    }));

    test('calling out shows the ongoing call while it rings, then talking', () => run((async) {
      signaling.onStart = ringing;
      calls().start(_sara, 'a_sara');
      async.flushMicrotasks();
      expect(ringer.log.last, 'ongoing c1 ringing');
      signaling.push('c1', CallServerState.accepted, acceptedAt: now);
      async.flushMicrotasks();
      expect(ringer.log.last, 'ongoing c1 talking');
      signaling.push('c1', CallServerState.ended, durationMs: 1000);
      async.flushMicrotasks();
      expect(ringer.log.last, 'hide');
    }));
  });

  group('hardening', () {
    void talk(FakeAsync async) {
      calls().ring(incoming());
      calls().answer();
      async.flushMicrotasks();
      expect(state(), isA<CallActive>());
    }

    test('a ring for another call while in one is turned away as busy', () => run((async) {
      talk(async);
      calls().ring(incoming('c30'));
      async.flushMicrotasks();
      expect(signaling.calls, contains('decline c30 busy'));
      expect((state() as CallActive).info.callId, 'c9');
      // The same call ringing again (a repeated push) is left alone.
      calls().ring(incoming('c9'));
      async.flushMicrotasks();
      expect(signaling.calls.where((c) => c.startsWith('decline c9')), isEmpty);
    }));

    test('crossed calls: hung up before the server answered leaves their call', () => run((async) {
      signaling.startGate = Completer();
      signaling.onStart = () => CallStartResult(
        callId: 'c5',
        state: CallServerState.accepted,
        ringUntil: now.add(CallTimings.ringTimeout),
        join: _join,
      );
      calls().start(_sara, 'a_sara');
      calls().hangUp();
      signaling.startGate!.complete();
      async.flushMicrotasks();
      expect(signaling.calls, contains('end c5'));
      expect(media.log, isEmpty);
      expect(state(), isA<CallIdle>());
    }));

    test('signing out ends the call first, with no ended screen', () => run((async) {
      talk(async);
      calls().endBeforeSignOut();
      async.flushMicrotasks();
      expect(signaling.calls, contains('end c9'));
      expect(media.log, contains('leave'));
      expect(state(), isA<CallIdle>());

      calls().ring(incoming('c31'));
      calls().endBeforeSignOut();
      async.flushMicrotasks();
      expect(signaling.calls, contains('decline c31'));
      expect(state(), isA<CallIdle>());

      // Nothing on: nothing to do.
      signaling.calls.clear();
      calls().endBeforeSignOut();
      async.flushMicrotasks();
      expect(signaling.calls, isEmpty);
    }));

    test('answering a phone call ends this one', () => run((async) {
      talk(async);
      calls().phoneCallStarted();
      async.flushMicrotasks();
      expect(signaling.calls, contains('end c9'));
      expect(state(), isA<CallEnded>());
    }));

    test('a reconnect that comes back keeps the call; one that does not ends it', () => run((async) {
      talk(async);
      media.emit(const MediaReconnecting());
      async.flushMicrotasks();
      expect((state() as CallActive).reconnecting, isTrue);
      async.elapse(const Duration(seconds: 5));
      media.emit(const MediaReconnected());
      async.flushMicrotasks();
      expect((state() as CallActive).reconnecting, isFalse);
      async.elapse(CallTimings.reconnectGrace);
      expect(state(), isA<CallActive>());

      media.emit(const MediaReconnecting());
      async.flushMicrotasks();
      async.elapse(CallTimings.reconnectGrace);
      expect(signaling.calls, contains('end c9'));
      final ended = state() as CallEnded;
      expect(ended.reason, CallEndReason.failed);
      expect(ended.message, 'Connection lost.');
    }));
  });

  group('calling or ringing', () {
    test('"Calling…" until their phone gets the ring, then "Ringing…"', () => run((async) {
      signaling.onStart = ringing;
      calls().start(_sara, 'a_sara');
      async.flushMicrotasks();
      // Placed, but their phone hasn't rung (offline, say).
      signaling.push('c1', CallServerState.ringing);
      async.flushMicrotasks();
      var s = state() as CallOutgoing;
      expect(s.ringing, isTrue);
      expect(s.delivered, isFalse);
      expect(s.statusText, 'Calling…');

      signaling.push('c1', CallServerState.ringing, ringingAt: now);
      async.flushMicrotasks();
      s = state() as CallOutgoing;
      expect(s.delivered, isTrue);
      expect(s.statusText, 'Ringing…');

      signaling.push('c1', CallServerState.accepted, acceptedAt: now);
      async.flushMicrotasks();
      expect(state(), isA<CallActive>());
    }));
  });
}
