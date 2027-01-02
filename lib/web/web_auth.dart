import 'dart:developer' as dev;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:digital_munshi/services/auth_service.dart';
import 'package:digital_munshi/web/browser/browser.dart';

/// The signed-in account, as the web pages show it.
@immutable
class WebAccount {
  final String name;
  final String email;
  final bool emailVerified;

  /// How it can sign in.
  final bool hasPassword;
  final bool hasGoogle;
  const WebAccount({
    required this.name,
    required this.email,
    required this.emailVerified,
    this.hasPassword = true,
    this.hasGoogle = false,
  });

  factory WebAccount.of(User user) {
    final email = user.email ?? '';
    final name = user.displayName?.trim() ?? '';
    bool has(String provider) =>
        user.providerData.any((p) => p.providerId == provider);
    return WebAccount(
      name: name.isNotEmpty ? name : email.split('@').first,
      email: email,
      emailVerified: user.emailVerified,
      hasPassword: has(AuthService.passwordProvider),
      hasGoogle: has(AuthService.googleProvider),
    );
  }
}

/// Signing in and out on the web and Windows. Failures are thrown as [AuthFailure].
abstract class WebAuth {
  /// The signed-in account, or null. [ready] is false until the browser's
  /// saved session has been checked.
  ValueListenable<WebAccount?> get account;
  ValueListenable<bool> get ready;

  Future<void> signIn(String email, String password);

  /// Makes an account and signs in to it. Its email isn't verified yet.
  Future<void> signUp(String name, String email, String password);

  /// Sends the email with the verification link again.
  Future<void> resendVerification();

  /// False hides everything that needs Google's window.
  bool get canUseGoogle;

  /// Makes an account on first use. Does nothing when the user closes the
  /// Google window.
  Future<void> signInWithGoogle();
  Future<void> resetPassword(String email);
  Future<void> signOut();

  /// Adds Google as a way to sign in. False when the user closes its window.
  Future<bool> connectGoogle();

  /// Adds email sign-in to a Google account. False when the user closes the
  /// Google window that may be needed to confirm it's them.
  Future<bool> setPassword(String password);

  /// Checks again whether the email is verified; true once it is.
  Future<bool> checkVerified();
}

/// [WebAuth] with Firebase. Email sign-in goes through the phone app's [AuthService], so the
/// rules and messages are the same.
class FirebaseWebAuth implements WebAuth {
  final FirebaseAuth _auth;
  final AuthService _service = AuthService();

  final _account = ValueNotifier<WebAccount?>(null);
  final _ready = ValueNotifier<bool>(false);

  /// While an account may be being made: it isn't shown until it has its
  /// profile.
  bool _making = false;

  String? _shownUid;

  FirebaseWebAuth(this._auth) {
    _auth.authStateChanges().listen((user) {
      // Signed out, or another account signed in from another tab: start
      // over, so nothing of the old account stays in memory.
      if (_shownUid != null && user?.uid != _shownUid) return reloadPage();
      if (!_making) _show(user);
      _ready.value = true;
    });
  }

  @override
  ValueListenable<WebAccount?> get account => _account;

  @override
  ValueListenable<bool> get ready => _ready;

  void _show(User? user) {
    _shownUid = user?.uid;
    _account.value = user == null ? null : WebAccount.of(user);
  }

  @override
  Future<void> signIn(String email, String password) =>
      _service.signInWithEmail(email, password);

  @override
  Future<void> signUp(String name, String email, String password) =>
      _make(() async {
        await _service.registerWithEmail(
          name: name,
          email: email,
          password: password,
        );
      });

  /// Runs [signIn], which may make an account, and then shows the account.
  Future<void> _make(Future<void> Function() signIn) async {
    _making = true;
    try {
      await signIn();
    } finally {
      _making = false;
      _show(_auth.currentUser);
    }
  }

  @override
  Future<void> resendVerification() => _service.resendVerificationEmail();

  @override
  bool get canUseGoogle => true;

  /// The browser version of Google sign-in: Firebase opens Google's window.
  /// (The phone's `GoogleSignIn.authenticate()` doesn't exist on web.)
  @override
  Future<void> signInWithGoogle() => _make(() async {
    try {
      final result = await _auth.signInWithPopup(
        GoogleAuthProvider()..setCustomParameters({'prompt': 'select_account'}),
      );
      final user = result.user;
      if (user != null && (result.additionalUserInfo?.isNewUser ?? false)) {
        await _service.createGoogleProfile(user);
      }
    } on FirebaseAuthException catch (e) {
      dev.log('Google sign-in: ${e.code}', name: 'WebAuth');
      final failure = googlePopupFailure(e.code);
      if (failure != null) throw failure;
    }
  });

  @override
  Future<void> resetPassword(String email) => _service.resetPassword(email);

  @override
  Future<bool> connectGoogle() =>
      _addSignIn((user) => user.linkWithPopup(GoogleAuthProvider()));

  @override
  Future<bool> setPassword(String password) => _addSignIn((user) async {
    final credential = EmailAuthProvider.credential(
      email: user.email ?? '',
      password: password,
    );
    try {
      await user.linkWithCredential(credential);
    } on FirebaseAuthException catch (e) {
      if (e.code != 'requires-recent-login') rethrow;
      // Signed in a while ago: confirm with Google, then try again.
      await user.reauthenticateWithPopup(GoogleAuthProvider());
      await user.linkWithCredential(credential);
    }
  });

  Future<bool> _addSignIn(Future<void> Function(User user) add) async {
    final user = _auth.currentUser;
    if (user == null) throw const AuthFailure('You are signed out.');
    try {
      await add(user);
    } on FirebaseAuthException catch (e) {
      dev.log('Adding a sign-in: ${e.code}', name: 'WebAuth');
      final failure = addSignInFailure(e.code);
      if (failure == null) return false;
      throw failure;
    }
    try {
      await user.reload();
    } catch (_) {
      // It was added; only showing it failed.
    }
    _show(_auth.currentUser);
    return true;
  }

  /// The page then reloads, which empties everything kept in memory.
  @override
  Future<void> signOut() => _auth.signOut();

  @override
  Future<bool> checkVerified() async {
    final verified = await _service.checkEmailVerified();
    if (verified) _show(_auth.currentUser);
    return verified;
  }
}

/// Like [googlePopupFailure], for adding a way to sign in.
AuthFailure? addSignInFailure(String code) => switch (code) {
  'credential-already-in-use' => const AuthFailure(
    'That Google account is already used by another account.',
  ),
  'email-already-in-use' => const AuthFailure(
    'That email is already used by another account.',
  ),
  'provider-already-linked' => const AuthFailure(
    'That sign-in method is already set up.',
  ),
  'user-mismatch' => const AuthFailure(
    'Choose the Google account you use for this app.',
  ),
  'weak-password' => const AuthFailure(
    'Password is too weak. Use at least 6 characters.',
  ),
  'requires-recent-login' => const AuthFailure(
    'Please sign out, sign in again, then try once more.',
  ),
  'popup-closed-by-user' ||
  'cancelled-popup-request' ||
  'user-cancelled' ||
  'popup-blocked' ||
  'network-request-failed' => googlePopupFailure(code),
  _ => const AuthFailure('Something went wrong. Please try again.'),
};

/// What to tell the user when Google's window fails with [code]; null when
/// they closed it themselves.
AuthFailure? googlePopupFailure(String code) => switch (code) {
  'popup-closed-by-user' ||
  'cancelled-popup-request' ||
  'user-cancelled' => null,
  'popup-blocked' => const AuthFailure(
    'Your browser blocked the Google window. Allow pop-ups for this site and '
    'try again.',
  ),
  'unauthorized-domain' => const AuthFailure(
    "Google sign-in doesn't work on this address. Use your email and "
    'password.',
  ),
  'account-exists-with-different-credential' => const AuthFailure(
    'An account already exists for this email. Sign in with your password.',
  ),
  'user-disabled' => const AuthFailure('This account has been disabled.'),
  'network-request-failed' => const AuthFailure(
    'No internet connection. Check your network and try again.',
  ),
  _ => const AuthFailure("Couldn't sign in with Google. Try again."),
};
