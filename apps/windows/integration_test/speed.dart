import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

/// Prints how fast the page is while it rests, [list] scrolls and the mouse
/// moves over the menu, and checks that a resting page draws nothing.
Future<void> checkSpeed(WidgetTester tester, Finder list) async {
  final mouse = TestPointer(9, PointerDeviceKind.mouse);
  await tester.sendEventToBinding(mouse.hover(tester.getCenter(list)));
  await tester.pump(const Duration(seconds: 1));

  Future<int> during(String doing, PointerEvent? Function(int i) event) async {
    final frames = <ui.FrameTiming>[];
    void add(List<ui.FrameTiming> more) => frames.addAll(more);
    SchedulerBinding.instance.addTimingsCallback(add);
    // The test tool draws all the time; this counts when the app wants to.
    var asked = 0;
    for (var i = 0; i < 40; i++) {
      if (tester.binding.hasScheduledFrame) asked++;
      if (event(i) case final e?) await tester.sendEventToBinding(e);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    // They arrive in groups, up to a second later.
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    SchedulerBinding.instance.removeTimingsCallback(add);
    String average(Duration Function(ui.FrameTiming) of) =>
        (frames.fold(0, (sum, f) => sum + of(f).inMicroseconds) /
                frames.length /
                1000)
            .toStringAsFixed(1);
    // ignore: avoid_print
    print(
      'SPEED $doing: ${average((f) => f.buildDuration)} + '
      '${average((f) => f.rasterDuration)} ms a frame, asked $asked of 40',
    );
    return asked;
  }

  // Only the blinking cursor.
  expect(await during('resting', (_) => null), lessThan(10));
  await during(
    'scrolling',
    (i) => mouse.scroll(Offset(0, i % 20 < 10 ? -100 : 100)),
  );
  await during('hovering', (i) => mouse.hover(Offset(120, 100 + i % 10 * 45)));
}
