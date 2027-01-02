import 'dart:developer' as dev;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:digital_munshi/cache/cache_owner.dart';
import 'package:digital_munshi/cache/sync/cloud_loads.dart';
import 'package:digital_munshi/providers/auth_provider/auth_provider.dart';
import 'package:digital_munshi/providers/business_provider/business_provider.dart';
import 'package:digital_munshi/providers/event_ledger_provider/event_ledger_provider.dart';
import 'package:digital_munshi/providers/expense_provider/expense_provider.dart';
import 'package:digital_munshi/providers/ledger_provider/ledger_provider.dart';
import 'package:digital_munshi/providers/participant_provider/participant_provider.dart';
import 'package:digital_munshi/providers/product_provider/product_provider.dart';
import 'package:digital_munshi/providers/project_provider/project_provider.dart';
import 'package:digital_munshi/providers/sale_provider/sale_provider.dart';
import 'package:digital_munshi/services/auth_service.dart';
import 'package:digital_munshi/web/desktop_extras.dart';
import 'package:digital_munshi/web/web_auth.dart';
import 'package:digital_munshi/web/web_photo.dart';
import 'package:digital_munshi_windows/auth/google_sign_in_page.dart';
import 'package:digital_munshi_windows/start/saved_loads.dart';

/// The website's sign-in for Windows. Signing in and out goes through the
/// phone app's [AuthController], which looks after the cache on this PC.
class WindowsAuth implements WebAuth {
  final ProviderContainer _container;

  /// Null: this build has no Google client.
  final GoogleSignInPage? _google;
  final _account = ValueNotifier<WebAccount?>(null);

  /// Null [google]: this build has no Google client.
  WindowsAuth(this._container, {GoogleSignInPage? google}) : _google = google {
    _container.listen(
      authControllerProvider,
      (_, now) => _show(now.value),
      fireImmediately: true,
    );
  }

  FirebaseAuth get _firebase => FirebaseAuth.instance;
  AuthController get _controller =>
      _container.read(authControllerProvider.notifier);

  @override
  ValueListenable<WebAccount?> get account => _account;

  /// The session is read before the app is shown.
  @override
  final ValueListenable<bool> ready = ValueNotifier(true);

  void _show(User? user) {
    final signedOut = _account.value != null && user == null;
    if (user != null) SavedLoads.owner = user.uid;
    _account.value = user == null ? null : WebAccount.of(user);
    if (!signedOut) return;
    // Once its pages are gone. The website reloads itself instead.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => _forget())
      ..ensureVisualUpdate();
  }

  /// Nothing of the old account stays in memory.
  void _forget() {
    if (_account.value != null) return;
    for (final provider in [
      businessProvider,
      saleProvider,
      productProvider,
      expenseProvider,
      participantProvider,
      ledgerProvider,
      eventLedgerProvider,
      projectProvider,
      storedPhotoProvider,
    ]) {
      _container.invalidate(provider);
    }
    DesktopExtras.chats.close();
    SavedLoads.owner = null;
    CloudLoads.clear();
  }

  @override
  Future<void> signIn(String email, String password) =>
      _controller.signIn(email, password);

  @override
  Future<void> signUp(String name, String email, String password) =>
      _controller.signUp(name, email, password);

  @override
  Future<void> resendVerification() => _controller.resendVerification();

  GoogleSignInPage get _googlePage =>
      _google ??
      (throw const AuthFailure(
        "Google sign-in isn't ready in the Windows app yet. Use your email "
        'and password. If you have no password, set one on the website under '
        'Profile.',
      ));

  @override
  bool get canUseGoogle => _google != null;

  @override
  Future<void> signInWithGoogle() async {
    final credential = await _googlePage.credential();
    if (credential == null) return;
    try {
      final result = await _firebase.signInWithCredential(credential);
      final user = result.user;
      if (user != null && (result.additionalUserInfo?.isNewUser ?? false)) {
        await AuthService().createGoogleProfile(user);
      }
    } on FirebaseAuthException catch (e) {
      dev.log('Google sign-in: ${e.code}', name: 'WindowsAuth');
      final failure = googlePopupFailure(e.code);
      if (failure != null) throw failure;
      return;
    }
    // As AuthController does: another account's cache goes first.
    final user = _firebase.currentUser;
    if (user != null) await CacheOwner.ensureOwner(user.uid);
    _container.invalidate(authControllerProvider);
    _container.read(authControllerProvider);
  }

  @override
  Future<void> resetPassword(String email) =>
      AuthService().resetPassword(email);

  @override
  Future<bool> connectGoogle() => _addSignIn((user) async {
    final credential = await _googlePage.credential();
    if (credential == null) return false;
    await user.linkWithCredential(credential);
    return true;
  });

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
      final google = await _googlePage.credential();
      if (google == null) return false;
      await user.reauthenticateWithCredential(google);
      await user.linkWithCredential(credential);
    }
    return true;
  });

  Future<bool> _addSignIn(Future<bool> Function(User user) add) async {
    final user = _firebase.currentUser;
    if (user == null) throw const AuthFailure('You are signed out.');
    try {
      if (!await add(user)) return false;
    } on FirebaseAuthException catch (e) {
      dev.log('Adding a sign-in: ${e.code}', name: 'WindowsAuth');
      final failure = addSignInFailure(e.code);
      if (failure == null) return false;
      throw failure;
    }
    try {
      await user.reload();
    } catch (_) {
      // It was added; only showing it failed.
    }
    _show(_firebase.currentUser);
    return true;
  }

  @override
  Future<void> signOut() => _controller.logout();

  @override
  Future<bool> checkVerified() async {
    final verified = await _controller.refreshUserStatus();
    if (verified) {
      // What was refused before is now downloaded again.
      CloudLoads.clear();
      _show(_firebase.currentUser);
    }
    return verified;
  }
}
