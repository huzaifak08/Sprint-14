import 'package:digital_munshi/services/chat_backup/chat_backup.dart';
import 'package:digital_munshi/services/chat_media.dart';
import 'package:digital_munshi/services/chat_voice_service.dart';
import 'package:digital_munshi/services/presence_service.dart';
import 'package:digital_munshi/services/savings_reminder_service.dart';
import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'dart:developer' as dev;

import 'package:digital_munshi/cache/cache_owner.dart';
import 'package:digital_munshi/cache/chat/chat_store.dart';
import 'package:digital_munshi/cache/init_cache.dart';
import 'package:digital_munshi/cache/sync/pending_sync.dart';
import 'package:digital_munshi/providers/app_provider_container.dart';
import 'package:digital_munshi/providers/call_provider/call_controller.dart';
import 'package:digital_munshi/providers/current_user_provider/current_user_provider.dart';
import 'package:digital_munshi/services/auth_service.dart';
import 'package:digital_munshi/helpers/recent_emails.dart';

part 'auth_provider.g.dart';

/// Global session state: the signed-in Firebase user, or null.
///
/// It never holds an error: sign-in / sign-up failures are thrown to the
/// calling screen as [AuthFailure]. (Putting errors in this shared state made
/// every screen listening to it react, e.g. duplicate snackbars.)
@Riverpod(keepAlive: true)
class AuthController extends _$AuthController {
  // A field initializer (not `late final` set in build) so rebuilding the
  // provider can't throw LateInitializationError.
  final AuthService _authService = AuthService();
  StreamSubscription<User?>? _authSub;
  bool _loggingOut = false;

  /// True while the user is signing out or deleting their account on
  /// purpose. The screen that started it navigates; the app-wide "session
  /// ended elsewhere" redirect (main.dart) must not also navigate, or the two
  /// fight and can leave the navigator with no screen at all.
  bool get signingOut => _loggingOut;

  @override
  FutureOr<User?> build() {
    // React to sessions ended outside the app (account disabled or deleted,
    // password changed elsewhere, token revoked). Only sign-OUTS are handled
    // here: sign-ins are applied by signIn/signUp after the cache owner
    // check, so dependent providers never read another account's cache.
    _authSub?.cancel();
    _authSub = _authService.authStateChanges.listen((user) {
      if (user == null && !_loggingOut && state.value != null) {
        dev.log("Session ended outside the app.", name: "AuthController");
        state = const AsyncData(null);
      }
    });
    ref.onDispose(() => _authSub?.cancel());

    // Cache ownership for an existing session is checked in main() before
    // the app starts, so this can stay synchronous.
    return FirebaseAuth.instance.currentUser;
  }

  /// Signs in. Returns [AuthResult.success] or [AuthResult.unverified];
  /// throws [AuthFailure] with a user-friendly message on failure.
  Future<AuthResult> signIn(String email, String password) async {
    final result = await _authService.signInWithEmail(email, password);
    await _applySignedInUser();
    return result;
  }

  /// Creates an account (always unverified at first). Throws [AuthFailure].
  Future<AuthResult> signUp(String name, String email, String password) async {
    final result = await _authService.registerWithEmail(
      name: name,
      email: email,
      password: password,
    );
    await _applySignedInUser();
    return result;
  }

  /// Signs in with Google. Returns null when the user backs out. Throws
  /// [GoogleLinkRequired] when the existing account's password is needed
  /// (finish with [linkGoogleWithPassword]), or [AuthFailure].
  Future<AuthResult?> signInWithGoogle() async {
    final result = await _authService.signInWithGoogle();
    if (result != null) await _applySignedInUser();
    return result;
  }

  /// Signs in to the existing account with its password and links Google.
  Future<AuthResult> linkGoogleWithPassword(
    GoogleLinkRequired pending,
    String password,
  ) async {
    final result = await _authService.linkGoogleWithPassword(
      email: pending.email,
      password: password,
      credential: pending.credential,
    );
    await _applySignedInUser();
    return result;
  }

  Future<void> _applySignedInUser() async {
    final user = FirebaseAuth.instance.currentUser;
    // Wipe another account's cache BEFORE dependents rebuild for this user.
    if (user != null) await CacheOwner.ensureOwner(user.uid);
    state = AsyncData(user);
  }

  /// Reloads the user; returns true once the email is verified.
  Future<bool> refreshUserStatus() async {
    final isVerified = await _authService.checkEmailVerified();
    if (isVerified) state = AsyncData(FirebaseAuth.instance.currentUser);
    return isVerified;
  }

  /// Throws [AuthFailure] if the email couldn't be sent.
  Future<void> resendVerification() => _authService.resendVerificationEmail();

  /// --- Sign Out ---
  /// 1. Tries to upload pending changes (max 10 s).
  /// 2. Removes this device's push token from the profile.
  /// 3. Wipes the local cache only if everything reached the cloud; otherwise
  ///    the cache is kept so the same account gets its changes back on the
  ///    next sign-in (a different account wipes it, see [CacheOwner]).
  Future<void> logout() async {
    _loggingOut = true;
    try {
      await _logout();
    } finally {
      _loggingOut = false;
    }
  }

  /// --- Delete Account ---
  /// Confirms it's the owner ([password], or Google when null) and deletes
  /// the account. Returns false if they backed out of Google; throws
  /// [AuthFailure] and changes nothing if confirming fails. The server then
  /// removes the account's cloud data, so everything on this device is wiped
  /// too, synced or not.
  ///
  /// With [deleteChatBackup], the chat backup on Google Drive goes too:
  /// once the identity is confirmed, before the account is deleted (that
  /// revokes the app's Google access). Best effort: it never blocks the
  /// deletion.
  Future<bool> deleteAccount({
    String? password,
    bool deleteChatBackup = false,
  }) async {
    final email = FirebaseAuth.instance.currentUser?.email;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    _loggingOut = true;
    try {
      if (!await _authService.confirmIdentity(password: password)) {
        return false;
      }
      await _endCall();

      if (deleteChatBackup && uid != null) {
        try {
          await ChatBackup.instance.turnOff(uid, deleteFromDrive: true);
        } catch (e) {
          dev.log("Chat backup not deleted: $e", name: "AuthController");
        }
      }

      // Stop every screen's cloud listener while still signed in, then
      // delete (see _endSession).
      final user = state.value;
      await _endSession();
      try {
        await _authService.deleteCurrentUser();
      } catch (_) {
        state = AsyncValue.data(user); // not deleted: back to normal
        rethrow;
      }

      await SavingsReminderService.instance.cancelAll();
      try {
        await LocalCacheManager.deleteAllCacheData();
        await CacheOwner.clear();
      } catch (e) {
        dev.log("Cache wipe after delete failed: $e", name: "AuthController");
      }
      // The account's chat history on this phone goes too.
      try {
        if (uid != null) {
          await ChatStore.deleteFor(uid);
          await ChatMedia.deleteFor(uid);
          await ChatBackup.instance.forget(uid);
        }
      } catch (e) {
        dev.log("Chat history wipe failed: $e", name: "AuthController");
      }
      if (email != null) await RecentEmails.forget(email);
      return true;
    } finally {
      _loggingOut = false;
    }
  }

  /// A call in progress ends first, while still signed in.
  Future<void> _endCall() async {
    try {
      await AppProviderContainer.instance
          .read(callControllerProvider.notifier)
          .endBeforeSignOut();
    } catch (e) {
      dev.log("Call not ended before sign-out: $e", name: "AuthController");
    }
  }

  Future<void> _logout() async {
    await _endCall();
    // Stay signed in (no loading state yet) while syncing: dependent
    // providers need the current user to upload and to remove the token.
    try {
      // Through the app's container, not this notifier's `ref`: the
      // providers it reads all depend on this one, and reading them via
      // `ref` is a CircularDependencyError in Riverpod 3 (it silently
      // skipped the upload and the token cleanup).
      await syncAllPending(
        AppProviderContainer.instance.read,
      ).timeout(const Duration(seconds: 10));
    } catch (e) {
      dev.log("Pre-logout sync incomplete: $e", name: "AuthController");
    }

    try {
      await AppProviderContainer.instance
          .read(currentUserProvider.notifier)
          .clearUser()
          .timeout(const Duration(seconds: 5));
    } catch (e) {
      dev.log("Device token cleanup skipped: $e", name: "AuthController");
    }

    // Planner reminders belong to this account: don't remind the next one.
    await SavingsReminderService.instance.cancelAll();

    // Show this account as offline before signing out.
    PresenceService.instance.goOffline();

    // This account's chat history and media stay on the phone, apart from
    // other accounts', for the next sign-in.
    await ChatVoicePlayer.instance.stop();

    try {
      if (!await LocalCacheManager.hasUnsyncedData()) {
        await LocalCacheManager.deleteAllCacheData();
        await CacheOwner.clear();
      } else {
        dev.log(
          "Unsynced changes kept on device for next sign-in.",
          name: "AuthController",
        );
      }
    } catch (e) {
      dev.log("Cache cleanup failed: $e", name: "AuthController");
    }

    await _endSession();
    await _authService.logout();
  }

  /// Marks the session as ended for the app BEFORE Firebase signs out.
  ///
  /// Providers watching this one rebuild for "no user" and cancel their live
  /// Firestore listeners (notifications, team, projects, ...). If Firebase
  /// signed out first, those listeners would fail with permission-denied.
  /// Goes straight to null, never loading: during loading `.value` still
  /// holds the old user, so dependents would re-fetch for it.
  Future<void> _endSession() async {
    state = const AsyncValue.data(null);
    // Riverpod rebuilds dependents on the next frame; wait for it so their
    // listeners are cancelled before the session goes away.
    await WidgetsBinding.instance.endOfFrame;
    await WidgetsBinding.instance.endOfFrame;
  }
}
