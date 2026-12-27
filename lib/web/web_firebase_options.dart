import 'package:firebase_core/firebase_core.dart';

/// The web app's Firebase settings (public, like google-services.json).
/// The API key is passed in at build time by the web workflow:
/// `--dart-define=FIREBASE_WEB_API_KEY=...`.
class WebFirebaseOptions {
  WebFirebaseOptions._();

  static const String _apiKey = String.fromEnvironment('FIREBASE_WEB_API_KEY');

  static FirebaseOptions get current {
    if (_apiKey.isEmpty) {
      throw StateError('FIREBASE_WEB_API_KEY was not set for this build.');
    }
    return const FirebaseOptions(
      apiKey: _apiKey,
      appId: '1:911681711269:web:36bac815263e2761d9f14c',
      messagingSenderId: '911681711269',
      projectId: 'sprint14-d3ab2',
      authDomain: 'sprint14-d3ab2.firebaseapp.com',
      storageBucket: 'sprint14-d3ab2.firebasestorage.app',
    );
  }
}
