import 'package:digital_munshi/web/browser/browser_stub.dart';
import 'package:digital_munshi/web/desktop_extras.dart';
import 'package:digital_munshi/web/widgets/windows_download.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _WindowsApp implements DesktopExtras {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  tearDown(() {
    DesktopExtras.app = null;
    lastOpened = null;
  });

  Future<void> open(WidgetTester tester) => tester.pumpWidget(
    const MaterialApp(home: Scaffold(body: WindowsDownloadButton())),
  );

  testWidgets('opens the page in the Microsoft Store', (tester) async {
    await open(tester);
    await tester.tap(find.text('Download for Windows'));
    expect(lastOpened, 'https://apps.microsoft.com/detail/9NZXJJRMGW5V');
  });

  testWidgets('is not in the Windows app itself', (tester) async {
    DesktopExtras.app = _WindowsApp();
    await open(tester);
    expect(find.text('Download for Windows'), findsNothing);
  });
}
