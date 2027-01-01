import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/helpers/app_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _long =
    "Couldn't save this sale because there is no internet. It stays on this "
    'PC and is sent to the cloud as soon as there is internet again.';

void main() {
  /// Shows [message] and gives the place of its card.
  Future<Rect> show(WidgetTester tester, String message, Size size) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: AppData.shared.navigatorKey,
        home: const Scaffold(),
      ),
    );
    AppToast.success(message);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
    final card = tester.getRect(find.byType(Dismissible));
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(Dismissible), findsNothing);
    return card;
  }

  const windows = TargetPlatformVariant({TargetPlatform.windows});

  testWidgets('fits its text, at the top right', (tester) async {
    const size = Size(1280, 800);
    final short = await show(tester, 'Saved', size);
    expect(short.width, lessThan(200));
    expect(short.topRight, const Offset(1268, 8));

    final long = await show(tester, _long, size);
    expect(long.width, 420);
    expect(long.height, greaterThan(short.height));
    expect(long.topRight, const Offset(1268, 8));
  }, variant: windows);

  testWidgets('stays inside a small window', (tester) async {
    final card = await show(tester, _long, const Size(320, 640));
    expect((card.left, card.right), (12, 308));
  }, variant: windows);

  testWidgets('is as wide as the screen on a phone', (tester) async {
    final card = await show(tester, 'Saved', const Size(390, 844));
    expect((card.left, card.right), (12, 378));
  });
}
