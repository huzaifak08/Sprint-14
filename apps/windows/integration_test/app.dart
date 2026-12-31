import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage_platform_interface/firebase_storage_platform_interface.dart'
    show FirebaseStoragePlatform;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:digital_munshi/providers/app_provider_container.dart';

import 'cloud.dart';

// What the tests on real Windows share: using the app and looking at it.

Future<void> useLocalServers() async {
  await FirebaseAuth.instance.useAuthEmulator(Cloud.host, Cloud.authPort);
  FirebaseFirestore.instance.useFirestoreEmulator(
    Cloud.host,
    Cloud.firestorePort,
  );
  // Not through FirebaseStorage: that ignores it on Windows.
  await FirebaseStoragePlatform.instance.useStorageEmulator(
    Cloud.host,
    Cloud.storagePort,
  );
}

/// Keeps the app running until [ready].
Future<void> until(
  WidgetTester tester,
  String what,
  Future<bool> Function() ready,
) async {
  final limit = DateTime.now().add(const Duration(seconds: 40));
  while (!await ready()) {
    if (DateTime.now().isAfter(limit)) {
      final shown = [
        for (final t in find.byType(Text).evaluate())
          (t.widget as Text).data ?? '',
      ];
      fail('Never happened: $what. On screen: ${shown.join(' | ')}');
    }
    await tester.pump(const Duration(milliseconds: 200));
  }
  debugPrint('OK $what');
}

Future<void> untilShown(WidgetTester tester, String text) => until(
  tester,
  'shows "$text"',
  () async => find.text(text).evaluate().isNotEmpty,
);

Future<void> untilWords(WidgetTester tester, String words) => until(
  tester,
  'says "$words"',
  () async => find.textContaining(words).evaluate().isNotEmpty,
);

/// Opens a page from the sidebar (behind a menu in a small window).
Future<void> goTo(WidgetTester tester, String page) async {
  final link = find.widgetWithText(ListTile, page);
  await until(tester, 'the menu has "$page"', () async {
    final menu = find.byTooltip('Menu');
    if (link.evaluate().isEmpty && menu.evaluate().isNotEmpty) {
      await tester.tap(menu);
      await tester.pump(const Duration(milliseconds: 600));
    }
    return link.evaluate().isNotEmpty;
  });
  await tester.ensureVisible(link);
  await tester.tap(link);
  await tester.pump(const Duration(milliseconds: 800));
  expect(tester.takeException(), isNull, reason: page);
}

void toLog(String name, Uint8List file) {
  final text = base64Encode(file);
  // Long lines get cut.
  for (var i = 0; i < text.length; i += 4000) {
    final end = i + 4000 < text.length ? i + 4000 : text.length;
    // ignore: avoid_print
    print('PAGE $name ${text.substring(i, end)}');
  }
}

/// Puts a picture of the window in the log, to compare with the website.
Future<void> picture(WidgetTester tester, String name) async {
  final view = tester.binding.renderViews.first;
  // ignore: invalid_use_of_protected_member
  final image = await (view.layer! as OffsetLayer).toImage(
    Offset.zero & (view.size * view.flutterView.devicePixelRatio),
  );
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  toLog(name, png!.buffer.asUint8List());
}

T read<T>(dynamic provider) =>
    AppProviderContainer.instance.read(provider) as T;

/// What Windows shows in its list of notifications, in words; also puts a
/// picture of it in the log.
Future<String> notificationsShown(String name) async {
  final screen = await Process.run('powershell', [
    '-ExecutionPolicy',
    'Bypass',
    '-File',
    'integration_test/screen.ps1',
    name,
  ]);
  // ignore: avoid_print
  print(screen.stdout);
  return screen.stdout as String;
}
