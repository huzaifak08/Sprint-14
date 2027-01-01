import 'package:digital_munshi/web/browser/browser_stub.dart';
import 'package:digital_munshi/web/desktop_extras.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

class _WindowsApp implements DesktopExtras {
  @override
  Widget unreadChats() => const SizedBox.shrink();

  @override
  Widget chatsPage() => const SizedBox.shrink();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  setUpWeb();
  tearDown(() {
    DesktopExtras.app = null;
    lastOpened = null;
  });

  final button = find.text('Download for Windows');
  final icon = find.byTooltip('Download for Windows');

  void expectTopRight(WidgetTester tester, Finder what, Size size) {
    final at = tester.getRect(what);
    expect(at.top, lessThan(60));
    expect(at.right, greaterThan(size.width - 100));
  }

  testWidgets('opens the Microsoft Store, from the top right', (tester) async {
    const size = Size(1280, 800);
    await openWeb(tester, size: size);
    expectTopRight(tester, button, size);
    await tester.tap(button);
    expect(lastOpened, 'https://apps.microsoft.com/detail/9NZXJJRMGW5V');
  });

  testWidgets('is an icon on a phone', (tester) async {
    const size = Size(320, 640);
    await openWeb(tester, size: size);
    expect(button, findsNothing);
    expectTopRight(tester, icon, size);
    expect(tester.takeException(), isNull);
  });

  testWidgets('is not in the Windows app itself', (tester) async {
    DesktopExtras.app = _WindowsApp();
    await openWeb(tester, size: const Size(1280, 800));
    expect(button, findsNothing);
    expect(icon, findsNothing);
  });
}
