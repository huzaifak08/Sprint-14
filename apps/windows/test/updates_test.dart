import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:digital_munshi/helpers/app_data.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:digital_munshi_windows/updates/update_button.dart';
import 'package:digital_munshi_windows/updates/updates.dart';

void main() {
  test('updates only to a newer version', () {
    expect(isNewer('0.1.10', '0.1.9'), isTrue);
    expect(isNewer('1.0.0', '0.9.9'), isTrue);
    for (final (a, b) in [
      ('0.1.9', '0.1.9'),
      ('0.1.8', '0.1.9'),
      ('x', '0.1.9'),
      ('0.2', '0.1.9'),
      ('../0.2.0', '0.1.9'),
    ]) {
      expect(isNewer(a, b), isFalse, reason: '$a, $b');
    }
  });

  test('installs the newest version, but not a damaged one', () async {
    HttpOverrides.global = null; // the widget tests block the network
    final setup = List.filled(300000, 7);
    var hash = '${sha256.convert(setup)}';
    final asked = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      asked.add(request.uri.path);
      if (request.uri.path == '/update.json') {
        request.response.write(
          jsonEncode({'version': '0.1.50', 'sha256': hash}),
        );
      } else if (request.uri.path == '/digital-munshi-setup-0.1.50.exe') {
        request.response.add(setup);
      } else {
        request.response.statusCode = 404;
      }
      request.response.close();
    });
    final started = <String>[];
    var quits = 0;
    Updates create(String current) => Updates(
      current: current,
      releases: 'http://localhost:${server.port}',
      start: (program, arguments) async {
        started.add('$program ${arguments.join(' ')}');
      },
      quit: () => quits++,
    );

    final same = create('0.1.50');
    expect(await same.check(ask: true), UpdateCheck.upToDate);
    expect((same.newest, same.shouldAsk), (null, false));

    final old = create('0.1.40');
    expect(await old.check(ask: true), UpdateCheck.found);
    expect((old.newest, old.shouldAsk), ('0.1.50', true));
    // Nothing is downloaded before the person agrees.
    expect(asked.toSet(), {'/update.json'});
    await old.install();
    expect(
      started.single,
      endsWith('digital-munshi-setup.exe /SILENT /NORESTART'),
    );
    expect(quits, 1);
    final file = File(started.single.split(' /').first);
    expect(await file.readAsBytes(), setup);
    await file.parent.delete(recursive: true);

    hash = '0' * 64;
    final damaged = create('0.1.40');
    await damaged.check();
    expect(damaged.shouldAsk, isFalse);
    await damaged.install();
    expect((damaged.failed, damaged.installing), (true, false));

    await server.close(force: true);
    expect(await damaged.check(), UpdateCheck.failed);
    expect((started.length, quits), (1, 1));
  });

  Future<void> show(WidgetTester tester, Updates updates) => tester.pumpWidget(
    MaterialApp(
      theme: glassTheme,
      navigatorKey: AppData.shared.navigatorKey,
      home: Scaffold(body: Center(child: UpdateButton(updates))),
    ),
  );

  testWidgets('asks once, and keeps a button after Later', (tester) async {
    final updates = _Fake();
    await show(tester, updates);
    expect(find.byTooltip('Check for updates'), findsOneWidget);

    updates.find();
    await tester.pumpAndSettle();
    expect(find.textContaining('from 0.1.40 to 0.1.50'), findsOneWidget);
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(updates.installs, 0);

    await tester.tap(find.byTooltip('Update to 0.1.50'));
    await tester.pumpAndSettle();
    // With the keyboard, as integration_test/update.ps1 does.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(updates.installs, 1);
  });

  testWidgets('says so when there is nothing newer, or no internet', (
    tester,
  ) async {
    final updates = _Fake();
    await show(tester, updates);
    for (final (result, message) in [
      (UpdateCheck.upToDate, 'You have the newest version'),
      (UpdateCheck.failed, "Couldn't check for updates"),
    ]) {
      updates.result = result;
      await tester.tap(find.byTooltip('Check for updates'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.textContaining(message), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('no button without a version, as while developing', (t) async {
    await show(t, Updates());
    expect(find.byType(IconButton), findsNothing);
  });
}

class _Fake extends Updates {
  UpdateCheck result = UpdateCheck.upToDate;
  int installs = 0;
  _Fake() : super(current: '0.1.40');

  void find() {
    newest = '0.1.50';
    shouldAsk = true;
    notifyListeners();
  }

  @override
  Future<UpdateCheck> check({bool ask = false}) async => result;

  @override
  Future<void> install() async => installs++;
}
