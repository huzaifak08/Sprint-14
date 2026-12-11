import 'package:digital_munshi/services/participant_service.dart';
import 'package:flutter_test/flutter_test.dart';

// Must give the same keys as emailKey in functions/src/accounts.js
// (see functions/test/accounts.test.js), or invites won't find people.
void main() {
  test('trimmed and lowercased', () {
    expect(
      ParticipantService.emailKey('  Sam.Khan@Example.COM '),
      'sam.khan@example.com',
    );
  });

  test('nothing usable gives null', () {
    expect(ParticipantService.emailKey(''), isNull);
    expect(ParticipantService.emailKey('   '), isNull);
    expect(ParticipantService.emailKey('a/b@example.com'), isNull);
  });
}
