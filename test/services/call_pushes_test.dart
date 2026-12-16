import 'package:flutter_test/flutter_test.dart';
import 'package:digital_munshi/models/call_model.dart';
import 'package:digital_munshi/services/calls/call_pushes.dart';

void main() {
  test('a ring push (or a call notification launch) describes the call', () {
    final info = CallPushes.infoOf({
      'type': 'call.ring',
      'callId': 'c1',
      'chatId': 'a_b',
      'callerId': 'a',
      'callerName': 'Ali',
      'callType': 'audio',
      'ringUntil': '1800000030000', // pushes carry strings
    })!;
    expect(info.callId, 'c1');
    expect(info.peer.uid, 'a');
    expect(info.peer.name, 'Ali');
    expect(info.role, CallRole.callee);
    expect(info.ringUntil.millisecondsSinceEpoch, 1800000030000);
    // From the native side ringUntil is a number.
    expect(
      CallPushes.infoOf({
        'callId': 'c1',
        'chatId': 'a_b',
        'callerId': 'a',
        'ringUntil': 1800000030000,
      })!.peer.name,
      '',
    );
  });

  test('an incomplete push is ignored', () {
    expect(CallPushes.infoOf({'callId': 'c1', 'chatId': 'a_b'}), isNull);
    expect(
      CallPushes.infoOf({'callId': 'c1', 'chatId': 'a_b', 'callerId': 'a', 'ringUntil': 'x'}),
      isNull,
    );
  });
}
