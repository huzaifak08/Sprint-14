import 'package:flutter_test/flutter_test.dart';
import 'package:digital_munshi_windows/sync/upload_watcher.dart';
import 'package:digital_munshi_windows/trial/trial_app.dart';
import 'package:digital_munshi_windows/trial/trial_home_page.dart';

void main() {
  testWidgets('says why it could not start', (tester) async {
    await tester.pumpWidget(const TrialApp(startProblem: 'no key'));
    expect(find.textContaining('no key'), findsOneWidget);
  });

  test('each upload status has its own words', () {
    final words = {
      for (final online in [true, false])
        for (final waiting in [true, false])
          UploadStatusLabel.describe(
            UploadStatus(online: online, waiting: waiting),
          ).$2,
    };
    expect(words, {
      'All saved',
      'Uploading…',
      'Offline',
      'Offline · saved on this PC',
    });
  });
}
