import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';

/// Compares the app as it is with the moving glass of the phone and the
/// website, on the same page and PC: resting, scrolling and hovering.
Future<void> expectFast(WidgetTester tester, Finder list) async {
  final before = await _measure(tester, list, live: true);
  final now = await _measure(tester, list, live: false);
  for (final doing in now.keys) {
    // ignore: avoid_print
    print('SPEED $doing: moving glass ${before[doing]}, now ${now[doing]}');
  }
  // Only the blinking cursor.
  expect(now['resting']!.asked, lessThan(10));
  for (final doing in ['scrolling', 'hovering']) {
    expect(now[doing]!.drawing, lessThan(before[doing]!.drawing));
  }
}

Future<Map<String, _Speed>> _measure(
  WidgetTester tester,
  Finder list, {
  required bool live,
}) async {
  GlassEffects.liveForTest = live;
  await tester.binding.reassembleApplication();
  await tester.pump(const Duration(seconds: 2));
  final middle = tester.getCenter(list);
  final mouse = TestPointer(9, PointerDeviceKind.mouse);
  await tester.sendEventToBinding(mouse.hover(middle));

  Future<_Speed> during(Future<void> Function(int step) step) async {
    final frames = <ui.FrameTiming>[];
    SchedulerBinding.instance.addTimingsCallback(frames.addAll);
    var asked = 0;
    for (var i = 0; i < 40; i++) {
      if (tester.binding.hasScheduledFrame) asked++;
      await step(i);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    // They arrive in groups, up to a second later.
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    SchedulerBinding.instance.removeTimingsCallback(frames.addAll);
    return _Speed(frames, asked);
  }

  final speeds = {
    'resting': await during((_) async {}),
    'scrolling': await during(
      (i) => tester.sendEventToBinding(
        mouse.scroll(Offset(0, i % 20 < 10 ? -100 : 100)),
      ),
    ),
    'hovering': await during(
      (i) => tester.sendEventToBinding(
        mouse.hover(Offset(120, 100 + (i % 10) * 45)),
      ),
    ),
  };
  GlassEffects.liveForTest = null;
  return speeds;
}

class _Speed {
  /// The test tool draws all the time, also when the app doesn't ask for it.
  final int frames;

  /// How often, of 40 looks, the app wanted to draw again.
  final int asked;

  /// Milliseconds to prepare and to draw a frame, on average.
  final double preparing;
  final double drawing;

  _Speed(List<ui.FrameTiming> all, this.asked)
    : frames = all.length,
      preparing = _average([for (final f in all) f.buildDuration]),
      drawing = _average([for (final f in all) f.rasterDuration]);

  static double _average(List<Duration> all) => all.isEmpty
      ? 0
      : all.fold(0, (sum, d) => sum + d.inMicroseconds) / all.length / 1000;

  @override
  String toString() =>
      '$frames frames, asked $asked, ${preparing.toStringAsFixed(1)} + '
      '${drawing.toStringAsFixed(1)} ms';
}
