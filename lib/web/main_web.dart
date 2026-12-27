import 'dart:developer' as dev;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:digital_munshi/web/web_app.dart';
import 'package:digital_munshi/web/web_auth.dart';
import 'package:digital_munshi/web/web_firebase_options.dart';

/// Entry point of the web version (`flutter build web -t
/// lib/web/main_web.dart`). The phone app starts in lib/main.dart.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  WebAuth? auth;
  try {
    await Firebase.initializeApp(options: WebFirebaseOptions.current);
    auth = FirebaseWebAuth(FirebaseAuth.instance);
  } catch (e) {
    dev.log('Web start failed: $e', name: 'Web');
  }
  runApp(WebApp(auth: auth));
}
