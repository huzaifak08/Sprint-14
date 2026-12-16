import 'package:cloud_firestore/cloud_firestore.dart';

/// Kinds of call. Only audio for now; video and screen share come later and
/// reuse the same call flow.
enum CallType {
  audio;

  static CallType parse(Object? v) =>
      CallType.values.where((t) => t.name == v).firstOrNull ?? CallType.audio;
}

/// This phone's side of the call.
enum CallRole { caller, callee }

/// A call's state on the server (calls/{callId}.state).
enum CallServerState {
  ringing,
  accepted,
  declined,
  cancelled,
  missed,
  busy,
  ended,
  failed;

  static CallServerState parse(Object? v) =>
      CallServerState.values.where((s) => s.name == v).firstOrNull ??
      CallServerState.failed;

  bool get isFinal => this != ringing && this != accepted;
}

/// Where the call's sound goes.
enum AudioRoute { earpiece, speaker, bluetooth, wired }

/// Who the call is with.
class CallPeer {
  final String uid;
  final String name;
  const CallPeer({required this.uid, this.name = ''});
}

/// One call, as this phone knows it.
class CallInfo {
  final String callId;
  final String chatId;
  final CallPeer peer;
  final CallRole role;
  final CallType type;

  /// When the ring ends (server clock).
  final DateTime ringUntil;

  const CallInfo({
    required this.callId,
    required this.chatId,
    required this.peer,
    required this.role,
    this.type = CallType.audio,
    required this.ringUntil,
  });

  bool get isCaller => role == CallRole.caller;
}

/// calls/{callId}: only the server writes it.
class CallDoc {
  final String id;
  final String chatId;
  final String callerId;
  final String calleeId;
  final CallType type;
  final CallServerState state;
  final DateTime? ringUntil;
  final DateTime? acceptedAt;

  /// When the callee's phone got the ring (null: not yet, maybe offline).
  final DateTime? ringingAt;
  final DateTime? endedAt;
  final String? endReason;
  final int durationMs;

  const CallDoc({
    required this.id,
    required this.chatId,
    required this.callerId,
    required this.calleeId,
    this.type = CallType.audio,
    required this.state,
    this.ringUntil,
    this.acceptedAt,
    this.ringingAt,
    this.endedAt,
    this.endReason,
    this.durationMs = 0,
  });

  factory CallDoc.fromMap(String id, Map<String, dynamic> m) => CallDoc(
    id: id,
    chatId: m['chatId'] as String? ?? '',
    callerId: m['callerId'] as String? ?? '',
    calleeId: m['calleeId'] as String? ?? '',
    type: CallType.parse(m['type']),
    state: CallServerState.parse(m['state']),
    ringUntil: _time(m['ringUntil']),
    acceptedAt: _time(m['acceptedAt']),
    ringingAt: _time(m['ringingAt']),
    endedAt: _time(m['endedAt']),
    endReason: m['endReason'] as String?,
    durationMs: (m['durationMs'] as num?)?.toInt() ?? 0,
  );

  static DateTime? _time(Object? v) => switch (v) {
    Timestamp t => t.toDate(),
    int ms => DateTime.fromMillisecondsSinceEpoch(ms),
    _ => null,
  };
}

/// Where and how to join a call's room (from the server, never stored).
class CallJoin {
  final String url;
  final String token;
  const CallJoin({required this.url, required this.token});
}

/// What startCall answered.
class CallStartResult {
  final String callId;
  final CallServerState state;
  final DateTime ringUntil;

  /// Set unless the other person is busy.
  final CallJoin? join;

  const CallStartResult({
    required this.callId,
    required this.state,
    required this.ringUntil,
    this.join,
  });
}

/// Why a call is over, as this phone tells it.
enum CallEndReason {
  /// Talked, then someone hung up.
  completed,

  /// Mine: nobody answered.
  noAnswer,

  /// Mine: they declined.
  declined,

  /// Mine: they were on another call.
  busy,

  /// I stopped it (cancelled while ringing, or declined).
  hungUp,

  /// Theirs: they stopped ringing before I answered, or it rang out.
  missed,

  /// The connection was lost, or the call couldn't start.
  failed;

  /// The caller may try again from the ended screen.
  bool get canCallAgain => this == noAnswer || this == declined || this == busy;
}

/// The one call on this phone, driving every call screen. Immutable.
sealed class CallState {
  const CallState();

  CallInfo? get info => null;
  bool get isIdle => this is CallIdle;
}

/// No call.
final class CallIdle extends CallState {
  const CallIdle();
}

/// I'm calling: [ringing] once the server has it.
final class CallOutgoing extends CallState {
  final CallPeer peer;
  final String chatId;
  @override
  final CallInfo? info;
  /// The server placed the call (I'm in its room, waiting).
  final bool ringing;

  /// Their phone got the ring: "Ringing…" rather than "Calling…" (an
  /// offline phone never rings).
  final bool delivered;

  const CallOutgoing({
    required this.peer,
    required this.chatId,
    this.info,
    this.ringing = false,
    this.delivered = false,
  });

  /// "Ringing…" once their phone rings, else "Calling…".
  String get statusText => ringing && delivered ? 'Ringing…' : 'Calling…';
}

/// Someone is calling me.
final class CallIncoming extends CallState {
  @override
  final CallInfo info;
  const CallIncoming(this.info);
}

/// Answered: joining the room.
final class CallConnecting extends CallState {
  @override
  final CallInfo info;
  const CallConnecting(this.info);
}

/// Talking.
final class CallActive extends CallState {
  @override
  final CallInfo info;

  /// When it was answered (the timer counts from here).
  final DateTime startedAt;
  final bool muted;
  final AudioRoute route;
  final List<AudioRoute> routes;
  final bool reconnecting;

  const CallActive({
    required this.info,
    required this.startedAt,
    this.muted = false,
    this.route = AudioRoute.earpiece,
    this.routes = const [AudioRoute.earpiece, AudioRoute.speaker],
    this.reconnecting = false,
  });

  CallActive copyWith({
    bool? muted,
    AudioRoute? route,
    List<AudioRoute>? routes,
    bool? reconnecting,
  }) => CallActive(
    info: info,
    startedAt: startedAt,
    muted: muted ?? this.muted,
    route: route ?? this.route,
    routes: routes ?? this.routes,
    reconnecting: reconnecting ?? this.reconnecting,
  );
}

/// Over. [canCallAgain] ones wait for Call again or Close; the others close
/// on their own after a moment.
final class CallEnded extends CallState {
  final CallPeer peer;
  final String chatId;
  @override
  final CallInfo? info;
  final CallEndReason reason;
  final Duration duration;

  /// For [CallEndReason.failed]: what to tell the user.
  final String? message;

  const CallEnded({
    required this.peer,
    required this.chatId,
    this.info,
    required this.reason,
    this.duration = Duration.zero,
    this.message,
  });

  bool get canCallAgain => info?.isCaller != false && reason.canCallAgain;
}
