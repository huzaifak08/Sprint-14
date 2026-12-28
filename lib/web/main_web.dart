import 'dart:developer' as dev;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:digital_munshi/providers/app_provider_container.dart';
import 'package:digital_munshi/web/storage/memory_database.dart';
import 'package:digital_munshi/web/web_address.dart';
import 'package:digital_munshi/web/web_app.dart';
import 'package:digital_munshi/web/web_auth.dart';
import 'package:digital_munshi/web/web_firebase_options.dart';

/// Entry point of the web version (`flutter build web -t
/// lib/web/main_web.dart`). The phone app starts in lib/main.dart.
Future<void> main() async {
  usePathUrlStrategy(); // /sales instead of /#/sales
  final binding = WidgetsFlutterBinding.ensureInitialized();
  // Read now: it's gone once the app starts navigating.
  final address = WebAddress.parse(binding.platformDispatcher.defaultRouteName);

  WebAuth? auth;
  try {
    await resetWebStorage();
    await Firebase.initializeApp(options: WebFirebaseOptions.current);
    auth = FirebaseWebAuth(FirebaseAuth.instance);
  } catch (e) {
    dev.log('Web start failed: $e', name: 'Web');
  }
  runApp(
    UncontrolledProviderScope(
      container: AppProviderContainer.instance,
      child: WebApp(auth: auth, address: address),
    ),
  );
}
