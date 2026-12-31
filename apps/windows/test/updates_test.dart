import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:digital_munshi/helpers/app_data.dart';
import 'package:digital_munshi/helpers/theme.dart';
import 'package:digital_munshi_windows/updates/installer_updates.dart';
import 'package:digital_munshi_windows/updates/store_updates.dart';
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
    InstallerUpdates create(String current) => InstallerUpdates(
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
    expect(damaged.problem, contains("Couldn't download"));
    expect(damaged.installing, isFalse);

    await server.close(force: true);
    expect(await damaged.check(), UpdateCheck.failed);
    expect((started.length, quits), (1, 1));
  });

  group('the Store copy', () {
    const runner = MethodChannel('digital_munshi/store');
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    late List<String> asked, opened;
    late Object? Function(String method) windows;

    setUp(() {
      asked = [];
      opened = [];
      windows = (method) => method == 'look' ? true : 'done';
      messenger.setMockMethodCallHandler(runner, (call) async {
        asked.add(call.method);
        return windows(call.method);
      });
    });
    tearDown(() => messenger.setMockMethodCallHandler(runner, null));

    StoreUpdates create({bool opens = true}) => StoreUpdates(
      current: '1.0.50',
      open: (page) async {
        opened.add('$page');
        return opens;
      },
    );

    test('asks the Store, and installs only when told to', () async {
      final updates = create();
      expect(await updates.check(ask: true), UpdateCheck.found);
      expect((updates.available, updates.shouldAsk), (true, true));
      expect(asked, ['look']);
      await updates.install();
      expect(asked, ['look', 'install']);
      expect(updates.problem, contains('Close Digital Munshi'));
      expect(opened, isEmpty);
    });

    test('nothing newer, or no answer', () async {
      final updates = create();
      windows = (_) => false;
      expect(await updates.check(), UpdateCheck.upToDate);
      windows = (_) => throw PlatformException(code: 'store');
      expect(await updates.check(), UpdateCheck.failed);
      await updates.install();
      expect(asked, ['look', 'look']);
    });

    test('opens the Store when Windows cannot install it', () async {
      for (final (opens, words) in [
        (true, 'The Microsoft Store opens'),
        (false, 'Open the Microsoft Store'),
      ]) {
        final updates = create(opens: opens);
        await updates.check();
        windows = (method) => method == 'look' ? true : 'failed';
        await updates.install();
        expect(updates.problem, contains(words));
        expect(updates.installing, isFalse);
      }
      expect(opened.toSet(), {'ms-windows-store://downloadsandupdates'});
    });

    test('a no in the window of Windows is no problem', () async {
      final updates = create();
      await updates.check();
      windows = (_) => 'cancelled';
      await updates.install();
      expect((updates.problem, updates.installing), (null, false));
      expect(opened, isEmpty);
    });

    test('Later stops it', () async {
      final updates = create();
      await updates.check();
      final installing = updates.install();
      updates.cancel();
      await installing;
      expect(asked, containsAll(['install', 'cancel']));
      expect((updates.problem, updates.installing), (null, false));
    });
  });

  Future<void> show(WidgetTester tester, Updates updates) => tester.pumpWidget(
    MaterialApp(
      theme: darkTheme,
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

    await tester.tap(find.byTooltip('Update Digital Munshi'));
    await tester.pumpAndSettle();
    // With the keyboard.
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
    await show(t, InstallerUpdates());
    expect(find.byType(IconButton), findsNothing);
  });
}

class _Fake extends InstallerUpdates {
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
