import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:digital_munshi/services/auth_service.dart';
import 'package:digital_munshi/web/web_app.dart';
import 'package:digital_munshi/web/web_auth.dart';

class _FakeAuth implements WebAuth {
  @override
  final ValueNotifier<WebAccount?> account = ValueNotifier<WebAccount?>(null);
  @override
  final ValueNotifier<bool> ready = ValueNotifier(true);

  AuthFailure? failure;
  final calls = <String>[];

  void _signedIn({bool verified = true}) => account.value = WebAccount(
    name: 'Ali',
    email: 'ali@mail.com',
    emailVerified: verified,
  );

  @override
  Future<void> signIn(String email, String password) async {
    calls.add('signIn $email');
    if (failure != null) throw failure!;
    _signedIn();
  }

  @override
  Future<void> signInWithGoogle() async {
    calls.add('google');
    if (failure != null) throw failure!;
    _signedIn();
  }

  @override
  Future<void> resetPassword(String email) async => calls.add('reset $email');

  @override
  Future<void> signOut() async => account.value = null;
}

Future<void> _open(WidgetTester tester, WebAuth? auth, {Size? size}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size ?? const Size(1280, 800);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(WebApp(auth: auth));
  await tester.pump();
}

Future<void> _fill(WidgetTester tester, String email, String password) async {
  await tester.enterText(find.byType(TextFormField).at(0), email);
  await tester.enterText(find.byType(TextFormField).at(1), password);
}

/// The glass backdrop never settles, so pump a fixed time.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

/// The default test font has very wide letters, which would report overflows
/// that can't happen; use the real Roboto that ships with Flutter.
Future<void> _loadRoboto() async {
  final dir =
      '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
  final loader = FontLoader('Roboto');
  for (final weight in ['Regular', 'Medium', 'Bold']) {
    final bytes = File('$dir/Roboto-$weight.ttf').readAsBytesSync();
    loader.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await loader.load();
}

void main() {
  setUpAll(_loadRoboto);

  testWidgets('signs in, shows the account, signs out', (tester) async {
    final auth = _FakeAuth();
    await _open(tester, auth);
    await _fill(tester, 'ali@mail.com', 'secret1');
    await tester.tap(find.text('SIGN IN'));
    await _settle(tester);

    expect(auth.calls, ['signIn ali@mail.com']);
    expect(find.text('ali@mail.com'), findsOneWidget);
    expect(find.text('Ali'), findsOneWidget);

    await tester.tap(find.text('Sign out'));
    await _settle(tester);
    expect(find.text('SIGN IN'), findsOneWidget);
  });

  testWidgets('checks the form before signing in', (tester) async {
    final auth = _FakeAuth();
    await _open(tester, auth);
    await tester.tap(find.text('SIGN IN'));
    await _settle(tester);
    expect(find.text('Email is required'), findsOneWidget);
    expect(find.text('Password is required'), findsOneWidget);
    expect(auth.calls, isEmpty);
  });

  testWidgets('shows a failure and can try again', (tester) async {
    final auth = _FakeAuth()..failure = const AuthFailure('Wrong password.');
    await _open(tester, auth);
    await _fill(tester, 'ali@mail.com', 'nope');
    await tester.tap(find.text('SIGN IN'));
    await _settle(tester);
    expect(find.text('Wrong password.'), findsOneWidget);

    auth.failure = null;
    await tester.tap(find.text('Continue with Google'));
    await _settle(tester);
    expect(find.text('Ali'), findsOneWidget);
  });

  testWidgets('sends a password reset', (tester) async {
    final auth = _FakeAuth();
    await _open(tester, auth);
    await _fill(tester, 'ali@mail.com', '');
    await tester.tap(find.text('Forgot password?'));
    await _settle(tester);
    await tester.tap(find.text('Send link'));
    await _settle(tester);
    expect(auth.calls, ['reset ali@mail.com']);
    expect(find.textContaining('a reset link is on its way'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5)); // the toast's timer
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('fits a small phone and says when it could not start', (
    tester,
  ) async {
    await _open(tester, _FakeAuth(), size: const Size(320, 568));
    expect(tester.takeException(), isNull);
    await _open(tester, null);
    expect(find.textContaining("couldn't start"), findsOneWidget);
  });

  test('Google window: closing it is not an error', () {
    expect(googlePopupFailure('popup-closed-by-user'), isNull);
    expect(
      googlePopupFailure('unauthorized-domain')!.message,
      contains('email and password'),
    );
    expect(googlePopupFailure('anything-else'), isNotNull);
  });
}
