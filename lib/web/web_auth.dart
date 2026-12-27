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
  const WebAccount({
    required this.name,
    required this.email,
    required this.emailVerified,
  });
}

/// Signing in and out on the web. Failures are thrown as [AuthFailure].
abstract class WebAuth {
  /// The signed-in account, or null. [ready] is false until the browser's
  /// saved session has been checked.
  ValueListenable<WebAccount?> get account;
  ValueListenable<bool> get ready;

  Future<void> signIn(String email, String password);

  /// Does nothing when the user closes the Google window.
  Future<void> signInWithGoogle();
  Future<void> resetPassword(String email);
  Future<void> signOut();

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

  /// While Google sign-in runs: the account isn't shown until it's known to
  /// be an existing one.
  bool _checkingGoogle = false;

  String? _shownUid;

  FirebaseWebAuth(this._auth) {
    _auth.authStateChanges().listen((user) {
      // Signed out, or another account signed in from another tab: start
      // over, so nothing of the old account stays in memory.
      if (_shownUid != null && user?.uid != _shownUid) return reloadPage();
      if (!_checkingGoogle) _show(user);
      _ready.value = true;
    });
  }

  @override
  ValueListenable<WebAccount?> get account => _account;

  @override
  ValueListenable<bool> get ready => _ready;

  void _show(User? user) {
    _shownUid = user?.uid;
    if (user == null) {
      _account.value = null;
      return;
    }
    final email = user.email ?? '';
    final name = user.displayName?.trim() ?? '';
    _account.value = WebAccount(
      name: name.isNotEmpty ? name : email.split('@').first,
      email: email,
      emailVerified: user.emailVerified,
    );
  }

  @override
  Future<void> signIn(String email, String password) =>
      _service.signInWithEmail(email, password);

  /// The browser version of Google sign-in: Firebase opens Google's window.
  /// (The phone's `GoogleSignIn.authenticate()` doesn't exist on web.)
  @override
  Future<void> signInWithGoogle() async {
    _checkingGoogle = true;
    try {
      final result = await _auth.signInWithPopup(
        GoogleAuthProvider()..setCustomParameters({'prompt': 'select_account'}),
      );
      // Version 1 has no sign-up on web: new accounts start in the phone app.
      if (result.additionalUserInfo?.isNewUser ?? false) {
        await _auth.signOut();
        throw const AuthFailure(
          'No Digital Munshi account uses that Google account yet. Open the '
          'phone app and tap Continue with Google there first.',
        );
      }
    } on FirebaseAuthException catch (e) {
      dev.log('Google sign-in: ${e.code}', name: 'WebAuth');
      final failure = googlePopupFailure(e.code);
      if (failure != null) throw failure;
    } finally {
      _checkingGoogle = false;
      _show(_auth.currentUser);
    }
  }

  @override
  Future<void> resetPassword(String email) => _service.resetPassword(email);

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
