import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets("the text is in the website's font", (tester) async {
    final theme = ThemeData(platform: TargetPlatform.windows);
    final asked = theme.textTheme.bodyMedium!.fontFamily;

    final fonts =
        jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
    final ours = fonts.singleWhere((f) => (f as Map)['family'] == asked) as Map;
    expect(
      ((ours['fonts'] as List).single as Map)['asset'],
      'fonts/Roboto-Regular.ttf',
    );
  });

  test("the phone app's pictures are there", () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const folder = 'packages/digital_munshi/assets/images';
    for (final name in ['logo.svg', 'google_g.svg']) {
      expect(await rootBundle.loadString('$folder/$name'), contains('<svg'));
    }
  });
}
