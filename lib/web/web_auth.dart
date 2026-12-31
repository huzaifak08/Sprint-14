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

/// Google sign-in made a new account, which only the phone app may do.
const newGoogleAccountFailure = AuthFailure(
  'No Digital Munshi account uses that Google account yet. Open the '
  'phone app and tap Continue with Google there first.',
);

/// Signing in and out on the web and Windows. Failures are thrown as [AuthFailure].
abstract class WebAuth {
  /// The signed-in account, or null. [ready] is false until the browser's
  /// saved session has been checked.
  ValueListenable<WebAccount?> get account;
  ValueListenable<bool> get ready;

  Future<void> signIn(String email, String password);

  /// False hides everything that needs Google's window.
  bool get canUseGoogle;

  /// Does nothing when the user closes the Google window.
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
    _account.value = user == null ? null : WebAccount.of(user);
  }

  @override
  Future<void> signIn(String email, String password) =>
      _service.signInWithEmail(email, password);

  @override
  bool get canUseGoogle => true;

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
        throw newGoogleAccountFailure;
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
