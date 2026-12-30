import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

Map<String, String> _locked(String path) {
  final packages = (loadYaml(File(path).readAsStringSync()) as Map)['packages'];
  return {
    for (final e in (packages as Map).entries)
      if ((e.value as Map)['source'] == 'hosted')
        e.key as String: (e.value as Map)['version'] as String,
  };
}

void main() {
  test('shared packages are on the phone app\'s versions', () {
    final phone = _locked('../../pubspec.lock');
    final windows = _locked('pubspec.lock');
    final different = [
      for (final e in windows.entries)
        if (phone.containsKey(e.key) && phone[e.key] != e.value)
          '${e.key}: phone ${phone[e.key]}, Windows ${e.value}',
    ];
    expect(different, isEmpty);
  });
}
