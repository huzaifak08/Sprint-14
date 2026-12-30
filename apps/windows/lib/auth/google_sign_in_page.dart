import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:digital_munshi/services/auth_service.dart';
import 'package:url_launcher/url_launcher.dart';

/// Google's sign-in page in the user's own browser, the way Google asks
/// Windows apps to do it: the browser hands the answer to a small server on
/// this PC (https://developers.google.com/identity/protocols/oauth2/native-app).
class GoogleSignInPage {
  final String clientId;
  final String clientSecret;
  final Future<void> Function(Uri page) _open;
  final http.Client Function() _client;
  final Duration patience;

  GoogleSignInPage({
    required this.clientId,
    required this.clientSecret,
    @visibleForTesting Future<void> Function(Uri page) open = _openBrowser,
    @visibleForTesting http.Client Function() client = http.Client.new,
    this.patience = const Duration(minutes: 2),
  }) : _open = open,
       _client = client;

  /// The project's "Desktop app" client, given to the build with
  /// `--dart-define`. Null without one.
  static GoogleSignInPage? fromBuild() {
    const id = String.fromEnvironment('GOOGLE_DESKTOP_CLIENT_ID');
    const secret = String.fromEnvironment('GOOGLE_DESKTOP_CLIENT_SECRET');
    return id.isEmpty || secret.isEmpty
        ? null
        : GoogleSignInPage(clientId: id, clientSecret: secret);
  }

  static Future<void> _openBrowser(Uri page) async {
    if (!await launchUrl(page, mode: LaunchMode.externalApplication)) {
      throw const AuthFailure("Couldn't open your browser. Try again.");
    }
  }

  static String _random() {
    final random = Random.secure();
    return base64Url
        .encode([for (var i = 0; i < 48; i++) random.nextInt(256)])
        .replaceAll('=', '');
  }

  /// Null when the user says no, or gives no answer within [patience].
  /// Throws [AuthFailure].
  Future<AuthCredential?> credential() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    try {
      final redirect = 'http://127.0.0.1:${server.port}';
      final state = _random();
      final verifier = _random();
      final challenge = base64Url
          .encode(sha256.convert(ascii.encode(verifier)).bytes)
          .replaceAll('=', '');
      final answer = _answer(server, state);
      await _open(
        Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
          'client_id': clientId,
          'redirect_uri': redirect,
          'response_type': 'code',
          'scope': 'openid email profile',
          'state': state,
          'code_challenge': challenge,
          'code_challenge_method': 'S256',
          'prompt': 'select_account',
        }),
      );
      final code = await answer.timeout(patience, onTimeout: () => null);
      if (code == null) return null;
      return GoogleAuthProvider.credential(
        idToken: await _idToken(code, verifier, redirect),
      );
    } finally {
      await server.close(force: true);
    }
  }

  /// The code Google's page sends back; null when the user said no.
  Future<String?> _answer(HttpServer server, String state) async {
    await for (final request in server) {
      final query = request.uri.queryParameters;
      // Anything else on this PC may ask, such as the browser for an icon.
      final ours = query['state'] == state;
      request.response
        ..statusCode = ours ? HttpStatus.ok : HttpStatus.notFound
        ..headers.contentType = ContentType.html
        ..write(ours ? _done : '');
      await request.response.close();
      if (ours) return query['code'];
    }
    return null;
  }

  static const _done =
      '<!doctype html><meta charset="utf-8"><title>Digital Munshi</title>'
      '<body style="font-family:sans-serif;text-align:center;margin-top:20vh">'
      '<h2>You can close this page</h2><p>Go back to Digital Munshi.</p>';

  Future<String> _idToken(String code, String verifier, String redirect) async {
    final client = _client();
    try {
      final response = await client
          .post(
            Uri.https('oauth2.googleapis.com', '/token'),
            body: {
              'client_id': clientId,
              'client_secret': clientSecret,
              'code': code,
              'code_verifier': verifier,
              'grant_type': 'authorization_code',
              'redirect_uri': redirect,
            },
          )
          .timeout(const Duration(seconds: 20));
      final token = response.statusCode == 200
          ? (jsonDecode(response.body) as Map<String, dynamic>)['id_token']
          : null;
      if (token is String) return token;
    } on Exception {
      // Said below; the details could hold the code.
    } finally {
      client.close();
    }
    throw const AuthFailure("Couldn't sign in with Google. Try again.");
  }
}
