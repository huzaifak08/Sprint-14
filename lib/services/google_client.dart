import 'package:google_sign_in/google_sign_in.dart';
import 'package:digital_munshi/helpers/constants.dart';

Future<void>? _googleInit;

/// The app's Google Sign-In, initialized once per isolate (sign-in, and
/// the Drive link for chat backups).
Future<GoogleSignIn> googleSignIn() async {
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
