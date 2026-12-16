import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:digital_munshi/helpers/call_constants.dart';

/// The app and the server must agree on the ring time and push names.
void main() {
  final js = File('functions/src/calls/constants.js').readAsStringSync();

  String jsValue(String pattern) {
    final m = RegExp(pattern).firstMatch(js);
    expect(m, isNotNull, reason: 'not found in constants.js: $pattern');
    return m!.group(1)!;
  }

  test('ring timeout matches the server', () {
    final seconds = int.parse(jsValue(r'RING_TIMEOUT_MS = (\d+) \* 1000'));
    expect(CallTimings.ringTimeout, Duration(seconds: seconds));
  });

  test('push types match the server', () {
    expect(CallPushType.ring, jsValue(r"PUSH = Object\.freeze\(\{[^}]*ring: '([^']+)'"));
    expect(CallPushType.stop, jsValue(r"PUSH = Object\.freeze\(\{[^}]*stop: '([^']+)'"));
    expect(CallPushType.missed, jsValue(r"PUSH = Object\.freeze\(\{[^}]*missed: '([^']+)'"));
    expect(CallPushType.isCall('chat.message'), isFalse);
    expect(CallPushType.isCall(CallPushType.ring), isTrue);
  });
}
