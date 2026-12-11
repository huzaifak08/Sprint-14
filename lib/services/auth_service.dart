import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/models/user_model.dart';
import 'dart:developer' as dev;

import 'package:digital_munshi/services/user_service.dart';

enum AuthResult { success, unverified, error }

/// A user-facing auth error. [message] is safe to show in the UI.
class AuthFailure implements Exception {
  final String message;
  final String? code;
  const AuthFailure(this.message, {this.code});

  @override
  String toString() => message;
}

/// Google sign-in found an account with the same email that Firebase won't
/// link on its own (an address Google isn't the authority for, e.g. a work
/// domain). The user proves the account is theirs with its password, then
/// Google is linked to it (see [AuthService.linkGoogleWithPassword]).
class GoogleLinkRequired extends AuthFailure {
  final String email;
  final AuthCredential credential;
  const GoogleLinkRequired(this.email, this.credential)
    : super(
        'An account already exists for this email. Enter its password to '
        'connect Google.',
      );
}

class AuthService {
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final UserService _userService = UserService();

  /// Firebase provider ids of the sign-in methods the app offers.
  static const String passwordProvider = 'password';
  static const String googleProvider = 'google.com';

  /// Whether the signed-in account can sign in with [providerId].
  bool hasProvider(String providerId) =>
      _auth.currentUser?.providerData.any((p) => p.providerId == providerId) ??
      false;

  // GoogleSignIn must be initialized exactly once before any other call.
  static Future<void>? _googleInit;

  Future<GoogleSignIn> _google() async {
    _googleInit ??= GoogleSignIn.instance.initialize(
      serverClientId: googleServerClientId,
    );
    try {
      await _googleInit;
    } catch (_) {
      _googleInit = null; // let the next attempt try again
      rethrow;
    }
    return GoogleSignIn.instance;
  }

  /// Shows the Google account picker and returns a Firebase credential for
  /// the chosen account, or null when the user backs out.
  Future<AuthCredential?> _googleCredential() async {
    try {
      final google = await _google();
      final account = await google.authenticate();
      final idToken = account.authentication.idToken;
      if (idToken == null) {
        throw const AuthFailure("Google didn't sign you in. Try again.");
      }
      return GoogleAuthProvider.credential(idToken: idToken);
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled ||
          e.code == GoogleSignInExceptionCode.interrupted) {
        return null;
      }
      dev.log(
        "Google sign-in error: ${e.code} ${e.description}",
        name: "AuthService",
      );
      final misconfigured =
          e.code == GoogleSignInExceptionCode.clientConfigurationError ||
          e.code == GoogleSignInExceptionCode.providerConfigurationError;
      throw AuthFailure(
        misconfigured
            ? 'Google sign-in is not set up for this version of the app.'
            : "Couldn't sign in with Google. Try again.",
      );
    }
  }

  /// --- 1. SESSION ---

  Stream<User?> get authStateChanges => _auth.authStateChanges();

  User? get currentUser => _auth.currentUser;

  Future<UserModel?> getCurrentUserProfile() async {
    final user = _auth.currentUser;
    if (user == null) return null;
    return _userService.getUserData(user.uid);
  }

  /// --- 2. REGISTRATION & VERIFICATION ---

  /// Creates the account, then (best effort) the profile document and the
  /// verification email. Only account creation can fail the sign-up: if the
  /// profile write fails, the profile is created on the next app start (see
  /// CurrentUserNotifier), so the user never ends up with a half-made
  /// account that can't sign up again ("email already in use").
  Future<AuthResult> registerWithEmail({
    required String name,
    required String email,
    required String password,
  }) async {
    final UserCredential credential;
    try {
      credential = await _auth.createUserWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
    } on FirebaseAuthException catch (e) {
      dev.log("Register error: ${e.code}", name: "AuthService");
      throw _toFailure(e);
    }

    final user = credential.user;
    if (user == null) throw const AuthFailure('Sign up failed. Try again.');

    try {
      await user.updateDisplayName(name);
    } catch (e) {
      dev.log("Display name not set: $e", name: "AuthService");
    }

    try {
      await _userService
          .saveOrUpdateUser(
            UserModel(
              uid: user.uid,
              name: name,
              email: email.trim().toLowerCase(),
              // Passwords are handled by Firebase Auth only; never store them.
              password: '',
              deviceTokens: const [],
              createdAt: DateTime.now(),
              isEmailVerified: false,
              isSynced: true,
            ),
          )
          .timeout(const Duration(seconds: 15));
    } catch (e) {
      dev.log("Profile will be created later: $e", name: "AuthService");
    }

    try {
      await user.sendEmailVerification();
    } catch (e) {
      dev.log("Verification email not sent yet: $e", name: "AuthService");
    }

    return AuthResult.unverified;
  }

  /// Resends the verification email. Throws [AuthFailure] on failure.
  Future<void> resendVerificationEmail() async {
    final user = _auth.currentUser;
    if (user == null) throw const AuthFailure('You are signed out.');
    if (user.emailVerified) return;
    try {
      await user.sendEmailVerification();
    } on FirebaseAuthException catch (e) {
      throw _toFailure(e);
    }
  }

  /// Reloads the user from Firebase. Returns true once the email is verified.
  /// Never throws (offline just returns false).
  Future<bool> checkEmailVerified() async {
    final user = _auth.currentUser;
    if (user == null) return false;
    try {
      await user.reload();
      final refreshed = _auth.currentUser;
      if (refreshed == null || !refreshed.emailVerified) return false;

      // Refresh the ID token so the backend sees email_verified = true.
      await refreshed.getIdToken(true);

      try {
        final profile = await getCurrentUserProfile();
        if (profile != null && !profile.isEmailVerified) {
          await _userService.saveOrUpdateUser(
            profile.copyWith(isEmailVerified: true),
          );
        }
      } catch (e) {
        dev.log("Profile verified flag not updated: $e", name: "AuthService");
      }
      return true;
    } catch (e) {
      dev.log("Verification check failed: $e", name: "AuthService");
      return false;
    }
  }

  /// --- 3. SIGN IN / PASSWORD ---

  Future<AuthResult> signInWithEmail(String email, String password) async {
    try {
      final credential = await _signIn(email.trim(), password);
      final user = credential.user;
      if (user != null && !user.emailVerified) return AuthResult.unverified;
      return AuthResult.success;
    } on FirebaseAuthException catch (e) {
      throw _toFailure(e);
    }
  }

  Future<UserCredential> _signIn(String email, String password) async {
    try {
      return await _auth.signInWithEmailAndPassword(
        email: email,
        password: password,
      );
    } on FirebaseAuthException catch (e) {
      // Older versions trimmed passwords at sign-up; keep those accounts
      // working if the typed password has surrounding spaces.
      final trimmed = password.trim();
      final badCredential =
          e.code == 'invalid-credential' || e.code == 'wrong-password';
      if (badCredential && trimmed != password && trimmed.isNotEmpty) {
        return _auth.signInWithEmailAndPassword(
          email: email,
          password: trimmed,
        );
      }
      rethrow;
    }
  }

  /// --- 4. GOOGLE ---

  /// Signs in with Google: a new account on first use, otherwise the
  /// existing account for that email (Firebase keeps one account per email
  /// and links Google to it). Returns null when the user backs out.
  /// Throws [GoogleLinkRequired] when the account's password is needed
  /// first, or [AuthFailure].
  Future<AuthResult?> signInWithGoogle() async {
    final credential = await _googleCredential();
    if (credential == null) return null;
    try {
      final result = await _auth.signInWithCredential(credential);
      final user = result.user;
      if (user == null) throw const AuthFailure('Sign in failed. Try again.');
      if (result.additionalUserInfo?.isNewUser ?? false) {
        await _createGoogleProfile(user);
      }
      return user.emailVerified ? AuthResult.success : AuthResult.unverified;
    } on FirebaseAuthException catch (e) {
      final email = e.email;
      if (e.code == 'account-exists-with-different-credential' &&
          email != null) {
        throw GoogleLinkRequired(email, e.credential ?? credential);
      }
      throw _toFailure(e);
    }
  }

  /// Best effort, like sign-up: if this fails the profile is created on the
  /// next start (CurrentUserNotifier).
  Future<void> _createGoogleProfile(User user) async {
    final email = (user.email ?? '').trim().toLowerCase();
    final name = user.displayName?.trim() ?? '';
    try {
      await _userService
          .saveOrUpdateUser(
            UserModel(
              uid: user.uid,
              name: name.isNotEmpty ? name : email.split('@').first,
              email: email,
              password: '',
              profilePic: user.photoURL,
              deviceTokens: const [],
              createdAt: DateTime.now(),
              isEmailVerified: user.emailVerified,
              isSynced: true,
            ),
          )
          .timeout(const Duration(seconds: 15));
    } catch (e) {
      dev.log("Profile will be created later: $e", name: "AuthService");
    }
  }

  /// Finishes [GoogleLinkRequired]: signs in with the existing account's
  /// password, then links Google to it so either works from now on.
  Future<AuthResult> linkGoogleWithPassword({
    required String email,
    required String password,
    required AuthCredential credential,
  }) async {
    try {
      final result = await _signIn(email.trim(), password);
      final user = result.user;
      if (user == null) throw const AuthFailure('Sign in failed. Try again.');
      try {
        await user.linkWithCredential(credential);
        await user.reload();
      } on FirebaseAuthException catch (e) {
        // Signed in either way; only the link failed.
        dev.log("Google link failed: ${e.code}", name: "AuthService");
      }
      final refreshed = _auth.currentUser;
      return (refreshed?.emailVerified ?? false)
          ? AuthResult.success
          : AuthResult.unverified;
    } on FirebaseAuthException catch (e) {
      throw _toFailure(e);
    }
  }

  /// Adds Google as a sign-in method to the signed-in account. Returns false
  /// when the user backs out. Throws [AuthFailure].
  Future<bool> connectGoogle() async {
    final user = _auth.currentUser;
    if (user == null) throw const AuthFailure('You are signed out.');
    final credential = await _googleCredential();
    if (credential == null) return false;
    try {
      await user.linkWithCredential(credential);
      await user.reload();
      return true;
    } on FirebaseAuthException catch (e) {
      throw _toFailure(e);
    }
  }

  /// Lets an account that signed up with Google also sign in with its
  /// email and [password]. Throws [AuthFailure].
  Future<void> setPassword(String password) async {
    final user = _auth.currentUser;
    final email = user?.email;
    if (user == null || email == null) {
      throw const AuthFailure('You are signed out.');
    }
    final credential = EmailAuthProvider.credential(
      email: email,
      password: password,
    );
    try {
      try {
        await user.linkWithCredential(credential);
      } on FirebaseAuthException catch (e) {
        if (e.code != 'requires-recent-login') rethrow;
        // Signed in a while ago: confirm with Google, then try again.
        if (!await _reauthenticateWithGoogle(user)) {
          throw const AuthFailure('Password not set.');
        }
        await user.linkWithCredential(credential);
      }
      await user.reload();
    } on FirebaseAuthException catch (e) {
      throw _toFailure(e);
    }
  }

  /// Confirms the signed-in user with Google. False when they back out.
  Future<bool> _reauthenticateWithGoogle(User user) async {
    final credential = await _googleCredential();
    if (credential == null) return false;
    await user.reauthenticateWithCredential(credential);
    return true;
  }

  Future<void> _signOutOfGoogle({bool disconnect = false}) async {
    try {
      final google = await _google();
      await (disconnect ? google.disconnect() : google.signOut());
    } catch (e) {
      dev.log("Google sign-out skipped: $e", name: "AuthService");
    }
  }

  /// Throws [AuthFailure] on failure.
  Future<void> resetPassword(String email) async {
    try {
      await _auth.sendPasswordResetEmail(email: email.trim());
    } on FirebaseAuthException catch (e) {
      throw _toFailure(e);
    }
  }

  Future<void> logout() async {
    final usedGoogle = hasProvider(googleProvider);
    await _auth.signOut();
    // Otherwise the next "Continue with Google" silently reuses this account.
    if (usedGoogle) await _signOutOfGoogle();
  }

  /// --- 5. ACCOUNT DELETION ---

  /// Step 1 of deleting the account: confirms it's the owner (with
  /// [password], or with Google when the account has no password). Firebase
  /// also only deletes accounts that signed in recently, which this
  /// satisfies. Returns false if the user backed out of Google. Throws
  /// [AuthFailure] (e.g. wrong password).
  Future<bool> confirmIdentity({String? password}) async {
    final user = _auth.currentUser;
    final email = user?.email;
    if (user == null || email == null) {
      throw const AuthFailure('You are signed out.');
    }
    try {
      if (password != null) {
        await _reauthenticate(user, email, password);
        return true;
      }
      return await _reauthenticateWithGoogle(user);
    } on FirebaseAuthException catch (e) {
      dev.log("Confirm identity error: ${e.code}", name: "AuthService");
      throw _toFailure(e);
    }
  }

  /// Step 2: deletes the Firebase account (call [confirmIdentity] first).
  /// The account's cloud data is removed by the `onAccountDeleted` Cloud
  /// Function. Throws [AuthFailure].
  Future<void> deleteCurrentUser() async {
    final user = _auth.currentUser;
    if (user == null) throw const AuthFailure('You are signed out.');
    final usedGoogle = hasProvider(googleProvider);
    try {
      await user.delete();
    } on FirebaseAuthException catch (e) {
      dev.log("Delete account error: ${e.code}", name: "AuthService");
      throw _toFailure(e);
    }
    // Also revoke the app's access to the Google account.
    if (usedGoogle) await _signOutOfGoogle(disconnect: true);
  }

  Future<void> _reauthenticate(User user, String email, String password) async {
    try {
      await user.reauthenticateWithCredential(
        EmailAuthProvider.credential(email: email, password: password),
      );
    } on FirebaseAuthException catch (e) {
      // Same leniency as sign-in for passwords saved with spaces.
      final trimmed = password.trim();
      final badCredential =
          e.code == 'invalid-credential' || e.code == 'wrong-password';
      if (badCredential && trimmed != password && trimmed.isNotEmpty) {
        await user.reauthenticateWithCredential(
          EmailAuthProvider.credential(email: email, password: trimmed),
        );
        return;
      }
      rethrow;
    }
  }

  /// --- 6. ERRORS ---

  AuthFailure _toFailure(FirebaseAuthException e) {
    final message = switch (e.code) {
      'invalid-credential' ||
      'wrong-password' ||
      'user-not-found' ||
      'INVALID_LOGIN_CREDENTIALS' =>
        'Incorrect email or password. Signed up with Google? Use Continue '
            'with Google.',
      'invalid-email' => 'That email address is not valid.',
      'user-disabled' => 'This account has been disabled.',
      'email-already-in-use' =>
        'An account already exists for this email. Sign in, or use Continue '
            'with Google.',
      'account-exists-with-different-credential' =>
        'An account already exists for this email. Sign in with your '
            'password first.',
      'credential-already-in-use' =>
        'That Google account is already used by another account.',
      'provider-already-linked' => 'That sign-in method is already set up.',
      'user-mismatch' => 'Choose the Google account you use for this app.',
      'weak-password' => 'Password is too weak. Use at least 6 characters.',
      'too-many-requests' =>
        'Too many attempts. Please wait a few minutes and try again.',
      'network-request-failed' =>
        'No internet connection. Check your network and try again.',
      'operation-not-allowed' =>
        'Email sign-in is not enabled. Contact support.',
      'missing-email' || 'channel-error' => 'Please fill in all fields.',
      'requires-recent-login' =>
        'Please sign out, sign in again, then try once more.',
      _ => 'Something went wrong. Please try again.',
    };
    return AuthFailure(message, code: e.code);
  }
}
