import 'dart:developer' as dev;
import 'dart:io';
import 'package:credential_manager/credential_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Saves sign-in passwords to the phone's password manager (Google Password
/// Manager on Android) and offers them back on the sign-in screen, through
/// Android's Credential Manager. Both show the system's own sheets.
///
/// Nothing here ever throws: if the phone has no password manager, or the
/// user says no, the app just carries on.
class PasswordVault {
  PasswordVault._();

  static final CredentialManager _manager = CredentialManager();
  static Future<void>? _init;

  /// Emails whose "save password?" offer the user turned down on this phone.
  static const String _declinedKey = 'dm-password-save-declined';

  static Future<bool> _ready() async {
    if (!Platform.isAndroid) return false;
    // Only offer what's on the phone: with nothing saved the picker returns
    // straight away instead of showing an empty "add account" screen.
    _init ??= _manager.init(preferImmediatelyAvailableCredentials: true);
    try {
      await _init;
      return true;
    } catch (e) {
      _init = null;
      dev.log('Credential Manager unavailable: $e', name: 'PasswordVault');
      return false;
    }
  }

  static String _normalize(String email) => email.trim().toLowerCase();

  /// Offers to save [email] + [password] (the system asks the user; an
  /// unchanged saved password is not asked about again). Skipped for an
  /// email whose offer was turned down before on this phone.
  static Future<void> offerToSave(String email, String password) async {
    final username = _normalize(email);
    if (username.isEmpty || password.isEmpty) return;
    if (!await _ready()) return;
    if (await _wasDeclined(username)) return;
    try {
      await _manager.savePasswordCredentials(
        PasswordCredential(username: username, password: password),
      );
    } on CredentialException catch (e) {
      if (e.code == 301) {
        await _rememberDeclined(username); // "Not now": don't keep asking
      } else {
        dev.log(
          'Password not saved: ${e.code} ${e.message}',
          name: 'PasswordVault',
        );
      }
    } catch (e) {
      dev.log('Password not saved: $e', name: 'PasswordVault');
    }
  }

  /// Shows the saved accounts for this app and returns the one picked, or
  /// null when none are saved or the user backs out.
  static Future<PasswordCredential?> pick() async {
    if (!await _ready()) return null;
    try {
      final result = await _manager.getCredentials(
        fetchOptions: FetchOptionsAndroid(passwordCredential: true),
      );
      final picked = result.passwordCredential;
      if ((picked?.username ?? '').isEmpty ||
          (picked?.password ?? '').isEmpty) {
        return null;
      }
      return picked;
    } on CredentialException catch (e) {
      // 201 cancelled, 202 none saved, 205 too many dismissals: all quiet.
      if (e.code != 201 && e.code != 202 && e.code != 205) {
        dev.log(
          'Saved passwords unavailable: ${e.code} ${e.message}',
          name: 'PasswordVault',
        );
      }
      return null;
    } catch (e) {
      dev.log('Saved passwords unavailable: $e', name: 'PasswordVault');
      return null;
    }
  }

  static Future<bool> _wasDeclined(String username) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return (prefs.getStringList(_declinedKey) ?? const []).contains(username);
    } catch (_) {
      return false;
    }
  }

  static Future<void> _rememberDeclined(String username) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = {...?prefs.getStringList(_declinedKey), username}.toList();
      await prefs.setStringList(_declinedKey, list);
    } catch (_) {}
  }

  /// Saving a new password (e.g. "Set a password") is a fresh decision, so
  /// a past "Not now" for that email no longer applies.
  static Future<void> forgetDeclined(String email) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final username = _normalize(email);
      final list = (prefs.getStringList(_declinedKey) ?? const <String>[])
          .where((e) => e != username)
          .toList();
      await prefs.setStringList(_declinedKey, list);
    } catch (_) {}
  }
}
