import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:digital_munshi/cache/init_cache.dart';
import 'package:digital_munshi/web/storage/memory_database.dart';
import 'package:digital_munshi/models/business_model.dart';
import 'package:digital_munshi/providers/business_provider/business_provider.dart';
import 'package:digital_munshi/services/auth_service.dart';
import 'package:digital_munshi/web/web_app.dart';
import 'package:digital_munshi/web/web_auth.dart';

class _FakeAuth implements WebAuth {
  @override
  final ValueNotifier<WebAccount?> account = ValueNotifier<WebAccount?>(null);
  @override
  final ValueNotifier<bool> ready = ValueNotifier(true);

  @override
  bool canUseGoogle = true;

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
  Future<void> signUp(String name, String email, String password) async {
    calls.add('signUp $name $email $password');
    if (failure != null) throw failure!;
    _signedIn(verified: false);
  }

  @override
  Future<void> resendVerification() async => calls.add('resend');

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

  @override
  Future<bool> connectGoogle() async => true;

  @override
  Future<bool> setPassword(String password) async => true;

  /// Whether the email has been verified meanwhile.
  bool verifiedNow = false;

  @override
  Future<bool> checkVerified() async {
    if (verifiedNow) _signedIn();
    return verifiedNow;
  }
}

/// The dashboard has its own tests; here it only has to open.
class _NoBusinesses extends BusinessNotifier {
  @override
  Future<List<BusinessModel>> build() async => [];
}

Future<void> _open(WidgetTester tester, WebAuth? auth, {Size? size}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size ?? const Size(1280, 800);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [businessProvider.overrideWith(_NoBusinesses.new)],
      child: WebApp(auth: auth),
    ),
  );
  await tester.pump();
}

Future<void> _fill(WidgetTester tester, String email, String password) async {
  await tester.enterText(find.byType(TextFormField).at(0), email);
  await tester.enterText(find.byType(TextFormField).at(1), password);
}

/// Pumps a fixed time: loading spinners never settle.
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
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await resetWebStorage(); // as main_web.dart does
  });
  tearDown(() => LocalCacheManager.database = null);

  testWidgets('signs in, shows the account, signs out', (tester) async {
    final auth = _FakeAuth();
    await _open(tester, auth);
    await _fill(tester, 'ali@mail.com', 'secret1');
    await tester.tap(find.text('SIGN IN'));
    await _settle(tester);

    expect(auth.calls, ['signIn ali@mail.com']);

    await tester.tap(find.byTooltip('Account'));
    await _settle(tester);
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
    expect(find.byTooltip('Account'), findsOneWidget);
  });

  testWidgets('no Google button in a build without its key', (tester) async {
    await _open(tester, _FakeAuth()..canUseGoogle = false);
    expect(find.text('SIGN IN'), findsOneWidget);
    expect(find.textContaining('Continue with Google'), findsNothing);
    expect(find.textContaining('password on the website'), findsOneWidget);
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

  testWidgets('an unverified account waits until it is verified', (
    tester,
  ) async {
    final auth = _FakeAuth().._signedIn(verified: false);
    await _open(tester, auth);
    await tester.tap(find.text("I've verified it"));
    await _settle(tester);
    expect(find.textContaining('Not verified yet'), findsOneWidget);
    auth.verifiedNow = true;
    await tester.tap(find.text("I've verified it"));
    await _settle(tester);
    expect(find.byTooltip('Account'), findsOneWidget);
  });

  Future<void> openSignUp(WidgetTester tester) async {
    await tester.ensureVisible(find.text('Create account'));
    await tester.tap(find.text('Create account'));
    await _settle(tester);
  }

  Future<void> signUp(
    WidgetTester tester, {
    String password = 'secret1',
    String repeat = 'secret1',
  }) async {
    final typed = [' Ali ', 'ali@mail.com', password, repeat];
    for (final (i, text) in typed.indexed) {
      await tester.enterText(find.byType(TextFormField).at(i), text);
    }
    await tester.ensureVisible(find.text('CREATE ACCOUNT'));
    await tester.tap(find.text('CREATE ACCOUNT'));
    await _settle(tester);
  }

  testWidgets('makes an account, which goes on once it is verified', (
    tester,
  ) async {
    final auth = _FakeAuth();
    await _open(tester, auth);
    await openSignUp(tester);

    await signUp(tester, password: 'short', repeat: 'other');
    expect(find.text('Use at least 6 characters'), findsOneWidget);
    expect(find.text('Passwords do not match'), findsOneWidget);
    expect(auth.calls, isEmpty);

    auth.failure = const AuthFailure('An account already exists.');
    await signUp(tester);
    expect(find.text('An account already exists.'), findsOneWidget);

    auth.failure = null;
    auth.calls.clear();
    await signUp(tester);
    expect(auth.calls, ['signUp Ali ali@mail.com secret1']);
    expect(find.text('Verify your email'), findsOneWidget);

    await tester.tap(find.text('Send the email again'));
    await _settle(tester);
    expect(auth.calls.last, 'resend');
    expect(find.text('Send the email again'), findsNothing); // for a minute
    await tester.pump(const Duration(seconds: 60));
    await tester.pump();
    expect(find.text('Send the email again'), findsOneWidget);

    // Nobody presses anything: the page looks by itself.
    auth.verifiedNow = true;
    await tester.pump(const Duration(seconds: 5));
    await _settle(tester);
    expect(find.byTooltip('Account'), findsOneWidget);
  });

  testWidgets('making an account fits a small phone, and can be left', (
    tester,
  ) async {
    await _open(tester, _FakeAuth(), size: const Size(320, 568));
    await openSignUp(tester);
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Sign in'));
    await tester.tap(find.text('Sign in'));
    await _settle(tester);
    expect(find.text('SIGN IN'), findsOneWidget);
  });

  testWidgets('fits a small phone and says when it could not start', (
    tester,
  ) async {
    await _open(tester, _FakeAuth(), size: const Size(320, 568));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox()); // a new start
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
