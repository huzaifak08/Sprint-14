import 'package:digital_munshi/cache/sync/cloud_loads.dart';
import 'package:digital_munshi_windows/start/saved_loads.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    CloudLoads.clear();
  });

  test('what was downloaded is known after a restart', () async {
    await SavedLoads.start(user: 'ali');
    CloudLoads.done(CloudLoads.businesses);
    final at = CloudLoads.all.value[CloudLoads.businesses]!.loadedAt;
    CloudLoads.failed(CloudLoads.ledger);
    await pumpEventQueue();

    final prefs = await SharedPreferences.getInstance();
    final kept = prefs.getString('windows-cloud-loads')!;
    CloudLoads.clear();
    await pumpEventQueue();
    await prefs.setString('windows-cloud-loads', kept);

    await SavedLoads.start(user: 'ali');
    expect(CloudLoads.all.value[CloudLoads.businesses]!.loadedAt, at);
    // Never downloaded, so not remembered as such.
    expect(CloudLoads.all.value[CloudLoads.ledger], isNull);
  });

  test('not for another account, nor when the cache is gone', () async {
    for (final next in ['sara', null]) {
      SharedPreferences.setMockInitialValues({
        'windows-cloud-loads':
            '{"user":"ali","loads":{"ledger":"2026-12-30T10:00:00.000"}}',
      });
      await SavedLoads.start(user: next);
      expect(CloudLoads.all.value, isEmpty);
    }
  });

  test('a damaged note is ignored', () async {
    SharedPreferences.setMockInitialValues({'windows-cloud-loads': '{"user"'});
    await SavedLoads.start(user: 'ali');
    expect(CloudLoads.all.value, isEmpty);
  });
}
