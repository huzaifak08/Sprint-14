import 'dart:async';
import 'dart:developer' as dev;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:digital_munshi/cache/cache_owner.dart';
import 'package:digital_munshi/cache/init_cache.dart';
import 'package:digital_munshi/providers/app_provider_container.dart';
import 'package:digital_munshi/web/web_firebase_options.dart';
import 'package:digital_munshi_windows/start/windows_storage.dart';
import 'package:digital_munshi_windows/trial/trial_app.dart';

/// Starts the app the way the phone's main.dart does: storage, Firebase, and
/// a cache that belongs to the signed-in account.
///
/// [connect] runs right after Firebase is set up; tests use it to point
/// Firebase at their own servers.
Future<void> startApp({Future<void> Function()? connect}) async {
  WidgetsFlutterBinding.ensureInitialized();
  String? problem;
  try {
    await useWindowsStorage();
    await LocalCacheManager.getDatabase();
    // Firebase on Windows takes a web app's settings.
    await Firebase.initializeApp(options: WebFirebaseOptions.current);
    await connect?.call();
    final user = await _savedSession();
    if (user != null) await CacheOwner.ensureOwner(user.uid);
  } catch (e, stack) {
    dev.log('Start failed', name: 'Windows', error: e, stackTrace: stack);
    problem = e.toString();
  }
  runApp(
    UncontrolledProviderScope(
      container: AppProviderContainer.instance,
      child: TrialApp(startProblem: problem),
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
