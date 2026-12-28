import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:digital_munshi/models/user_model.dart';
import 'package:digital_munshi/providers/current_user_provider/current_user_provider.dart';
import 'package:digital_munshi/web/web_auth.dart';
import 'package:digital_munshi/web/web_photo.dart';

import 'fakes.dart';

Future<void> _open(
  WidgetTester tester, {
  Size size = const Size(1280, 1000),
  String address = '/profile',
  bool google = false,
}) async {
  await openWeb(tester, size: size, address: address, googleAccount: google);
  // The pages' code is loaded with real async.
  await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
  await settle(tester);
}

void main() {
  setUpWeb();

  for (final size in [const Size(1280, 1000), const Size(320, 640)]) {
    testWidgets('shows the profile at $size', (tester) async {
      await _open(tester, size: size);
      expect(find.text('Email · verified'), findsOneWidget);
      expect(find.text('1 January 2026'), findsOneWidget);
      expect(find.text('Connect Google'), findsOneWidget);
      // Transactions and businesses, once downloaded.
      expect(find.text('2'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('opens from the account menu', (tester) async {
    await _open(tester, address: '/');
    await tester.tap(find.byTooltip('Account'));
    await settle(tester);
    await tester.tap(find.text('My profile'));
    await settle(tester);
    expect(find.text('Member since'), findsOneWidget);
  });

  testWidgets('changes the name, everywhere', (tester) async {
    await _open(tester);
    await tester.tap(find.text('Full name'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'A');
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(find.text('Enter at least 2 characters'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Ali Khan');
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(find.text('Ali Khan'), findsNWidgets(2));
    await tester.tap(find.byTooltip('Account'));
    await settle(tester);
    expect(find.text('Ali Khan'), findsNWidgets(3));
  });

  testWidgets('a password account: reset link, connect Google', (tester) async {
    await _open(tester);
    await tester.tap(find.text('Change password'));
    await settle(tester);
    expect(authCalls, isEmpty);
    await tester.tap(find.text('Send link'));
    await settle(tester);
    await tester.tap(find.text('Connect Google'));
    await settle(tester);
    expect(authCalls, ['reset ali@mail.com', 'connect Google']);
    await tester.pump(const Duration(seconds: 10)); // the messages go
  });

  testWidgets('a Google account can set a password', (tester) async {
    await _open(tester, google: true);
    expect(find.text('Connected'), findsOneWidget);
    await tester.tap(find.text('Set a password'));
    await settle(tester);
    final save = find.widgetWithText(FilledButton, 'Set password');
    await tester.enterText(find.byType(TextField).first, 'secret1');
    await tester.enterText(find.byType(TextField).last, 'other12');
    await tester.tap(save);
    await settle(tester);
    expect(find.text('Passwords do not match'), findsOneWidget);
    expect(authCalls, isEmpty);
    await tester.enterText(find.byType(TextField).last, 'secret1');
    await tester.tap(save);
    await settle(tester);
    expect(authCalls, ['set secret1']);
    expect(save, findsNothing);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('refresh asks for the profile again', (tester) async {
    await _open(tester);
    fetched.clear();
    await tester.tap(find.byTooltip('Refresh'));
    await settle(tester);
    expect(fetched, ['user']);
    expect(find.byTooltip('Refresh'), findsOneWidget);
  });

  test('the photo in Storage goes before the saved link', () async {
    Future<String?> photo(String? saved, String? stored) async {
      final container = ProviderContainer(
        overrides: [
          currentUserProvider.overrideWithBuild(
            (ref, _) => UserModel(
              uid: 'u1',
              name: 'Ali',
              email: '',
              password: '',
              profilePic: saved,
              deviceTokens: const [],
              createdAt: DateTime(2026),
              isEmailVerified: true,
              isSynced: true,
            ),
          ),
          storedPhotoProvider.overrideWith((ref, uid) async => stored),
        ],
      );
      addTearDown(container.dispose);
      container.listen(myPhotoProvider, (_, _) {});
      await container.read(currentUserProvider.future);
      await container.read(storedPhotoProvider('u1').future);
      return container.read(myPhotoProvider);
    }

    expect(await photo(null, 'https://new'), 'https://new');
    expect(await photo('https://old', 'https://new'), 'https://new');
    expect(await photo('/data/phone.jpg', 'https://new'), 'https://new');
    expect(await photo('https://google', null), 'https://google');
    expect(await photo('/data/phone.jpg', null), isNull);
  });

  test('closing the Google window is not an error', () {
    expect(addSignInFailure('popup-closed-by-user'), isNull);
    expect(
      addSignInFailure('credential-already-in-use')!.message,
      contains('another account'),
    );
    expect(addSignInFailure('anything'), isNotNull);
  });
}
