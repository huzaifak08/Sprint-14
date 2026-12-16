import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:digital_munshi/models/call_model.dart';

/// Why the server refused a call action (its HttpsError message), e.g.
/// 'chat-closed', 'already-in-call', 'already-answered', 'call-missed'.
class CallRefused implements Exception {
  final String code;
  const CallRefused(this.code);

  @override
  String toString() => 'CallRefused($code)';
}

/// Talks to the call functions and watches calls/{callId}. Every change to
/// a call goes through the server; this phone only asks.
abstract interface class CallSignaling {
  Future<CallStartResult> start(String chatId, CallType type);
  Future<CallJoin> answer(String callId);
  Future<void> decline(String callId, {bool busy = false});

  /// My phone got the ring (the caller then sees "Ringing…").
  Future<void> ringing(String callId);
  Future<void> cancel(String callId);
  Future<void> end(String callId);

  /// The call as the server has it (null until it exists).
  Stream<CallDoc?> watch(String callId);
}

class FirebaseCallSignaling implements CallSignaling {
  FirebaseCallSignaling({FirebaseFunctions? functions, FirebaseFirestore? db})
    : _functions = functions ?? FirebaseFunctions.instance,
      _db = db ?? FirebaseFirestore.instance;

  final FirebaseFunctions _functions;
  final FirebaseFirestore _db;

  static const _timeout = Duration(seconds: 20);

  Future<Map<String, dynamic>> _call(
    String name,
    Map<String, Object?> data,
  ) async {
    try {
      final res = await _functions
          .httpsCallable(
            name,
            options: HttpsCallableOptions(timeout: _timeout),
          )
          .call<Object?>(data);
      final body = res.data;
      return body is Map ? Map<String, dynamic>.from(body) : const {};
    } on FirebaseFunctionsException catch (e) {
      throw CallRefused(e.message ?? e.code);
    }
  }

  static CallJoin? _join(Map<String, dynamic> m) {
    final url = m['url'];
    final token = m['token'];
    if (url is! String || token is! String) return null;
    return CallJoin(url: url, token: token);
  }

  @override
  Future<CallStartResult> start(String chatId, CallType type) async {
    final m = await _call('startCall', {'chatId': chatId, 'type': type.name});
    return CallStartResult(
      callId: m['callId'] as String,
      state: CallServerState.parse(m['state']),
      ringUntil: DateTime.fromMillisecondsSinceEpoch(
        (m['ringUntil'] as num?)?.toInt() ?? 0,
      ),
      join: _join(m),
    );
  }

  @override
  Future<CallJoin> answer(String callId) async {
    final join = _join(await _call('answerCall', {'callId': callId}));
    if (join == null) throw const CallRefused('call-failed');
    return join;
  }

  @override
  Future<void> ringing(String callId) =>
      _call('ringingCall', {'callId': callId});

  @override
  Future<void> decline(String callId, {bool busy = false}) =>
      _call('declineCall', {'callId': callId, 'busy': busy});

  @override
  Future<void> cancel(String callId) => _call('cancelCall', {'callId': callId});

  @override
  Future<void> end(String callId) => _call('endCall', {'callId': callId});

  @override
  Stream<CallDoc?> watch(String callId) => _db
      .collection('calls')
      .doc(callId)
      .snapshots()
      .map((s) => s.exists ? CallDoc.fromMap(s.id, s.data()!) : null);
}
