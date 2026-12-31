import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:digital_munshi/cache/cache_owner.dart';
import 'package:digital_munshi/cache/init_cache.dart';
import 'package:digital_munshi/helpers/app_assets.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/providers/app_provider_container.dart';
import 'package:digital_munshi/web/browser/browser_stub.dart' as browser;
import 'package:digital_munshi/web/desktop_extras.dart';
import 'package:digital_munshi/web/web_app.dart';
import 'package:digital_munshi/web/web_auth.dart';
import 'package:digital_munshi/web/web_firebase_options.dart';
import 'package:digital_munshi_windows/auth/google_sign_in_page.dart';
import 'package:digital_munshi_windows/auth/windows_auth.dart';
import 'package:digital_munshi_windows/chat/windows_chat.dart';
import 'package:digital_munshi_windows/extras/windows_extras.dart';
import 'package:digital_munshi_windows/files/cloud_files.dart';
import 'package:digital_munshi_windows/reminders/windows_reminders.dart';
import 'package:digital_munshi_windows/start/saved_loads.dart';
import 'package:digital_munshi_windows/start/windows_storage.dart';
import 'package:digital_munshi_windows/updates/update_button.dart';
import 'package:digital_munshi_windows/updates/updates.dart';

/// Shows the website's own pages ([WebApp]) on top of the phone's offline
/// storage: storage, Firebase, and a cache that belongs to the signed-in
/// account.
///
/// [connect] runs right after Firebase is set up; tests use it to point
/// Firebase at their own servers.
Future<void> startApp({Future<void> Function()? connect}) async {
  WidgetsFlutterBinding.ensureInitialized();
  AppAssets.folder = 'packages/digital_munshi/assets/images';
  browser.saveTextFile = _saveTextFile;
  DesktopExtras.app = WindowsExtras();
  WebAuth? auth;
  var problem = '';
  try {
    final hadData = await useWindowsStorage();
    await LocalCacheManager.getDatabase();
    // Firebase on Windows takes a web app's settings.
    await Firebase.initializeApp(options: WebFirebaseOptions.current);
    CloudFiles(
      token: () async => FirebaseAuth.instance.currentUser?.getIdToken(),
    ).use();
    await connect?.call();
    final user = await _savedSession();
    if (user != null) await CacheOwner.ensureOwner(user.uid);
    await SavedLoads.start(user: hadData ? user?.uid : null);
    auth = WindowsAuth(
      AppProviderContainer.instance,
      google: GoogleSignInPage.fromBuild(),
    );
    WindowsReminders.start(AppProviderContainer.instance);
    WindowsChat.start(AppProviderContainer.instance);
  } catch (e, stack) {
    dev.log('Start failed', name: 'Windows', error: e, stackTrace: stack);
    problem = e.toString();
  }
  final updates = Updates.ofThisCopy()..start();
  runApp(
    UncontrolledProviderScope(
      container: AppProviderContainer.instance,
      child: WebApp(
        auth: auth,
        startFailure:
            "$appName couldn't start. Please send a picture of this.\n\n"
            '$problem',
        updateButton: UpdateButton(updates),
      ),
    ),
  );
}

/// The account that is still signed in from last time. Firebase loads it in
/// the background, and the app's providers read it only once.
Future<User?> _savedSession() =>
    FirebaseAuth.instance.authStateChanges().first.timeout(
      const Duration(seconds: 10),
      onTimeout: () => FirebaseAuth.instance.currentUser,
    );

/// The website's "Export": there the browser downloads the file.
void _saveTextFile(String name, String text) =>
    saveFile(name, 'text/csv', () async => utf8.encode(text));
