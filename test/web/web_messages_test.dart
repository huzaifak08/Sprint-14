import 'package:digital_munshi/web/widgets/web_messages.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('old figures say from which day they are', () {
    final now = DateTime(2026, 12, 30, 9);
    expect(loadedAtText(DateTime(2026, 12, 30, 8, 5), now), '8:05 AM');
    expect(
      loadedAtText(DateTime(2026, 12, 28, 15, 45), now),
      '28 Dec 2026, 3:45 PM',
    );
  });
}
