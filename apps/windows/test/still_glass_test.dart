import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';

void main() {
  Widget page() => MaterialApp(
    theme: glassTheme,
    builder: (context, child) => GlassBackground(child: child!),
    home: const Scaffold(
      body: GlassBlur(borderRadius: BorderRadius.zero, child: Text('Hi')),
    ),
  );

  for (final live in [true, false]) {
    testWidgets('the glass ${live ? 'moves' : 'stands still'}', (tester) async {
      GlassEffects.liveForTest = live;
      addTearDown(() => GlassEffects.liveForTest = null);
      await tester.pumpWidget(page());
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(BackdropFilter), live ? findsOneWidget : findsNothing);
      await tester.binding.delayed(const Duration(milliseconds: 50));
      expect(tester.binding.hasScheduledFrame, live);
      await tester.pumpWidget(const SizedBox()); // stops the clock
    });
  }
}
