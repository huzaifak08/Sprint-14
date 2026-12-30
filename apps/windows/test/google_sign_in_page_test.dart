import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:digital_munshi/services/auth_service.dart';
import 'package:digital_munshi_windows/auth/google_sign_in_page.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  /// What the user's browser does with Google's page.
  Future<int> visit(Uri page, Map<String, String> answer) async {
    final client = HttpClient();
    final address = Uri.parse(page.queryParameters['redirect_uri']!);
    final request = await client.getUrl(
      address.replace(queryParameters: answer),
    );
    final response = await request.close();
    await response.drain<void>();
    client.close();
    return response.statusCode;
  }

  GoogleSignInPage signIn(
    Future<void> Function(Uri page) open, {
    MockClient? google,
    Duration patience = const Duration(seconds: 5),
  }) => GoogleSignInPage(
    clientId: 'client',
    clientSecret: 'not-secret',
    open: open,
    client: () => google ?? MockClient((_) async => http.Response('', 500)),
    patience: patience,
  );

  test('asks Google, and signs in with its answer', () async {
    late Uri page;
    late Map<String, String> sent;
    final credential = await signIn(
      (p) async {
        page = p;
        visit(p, {'state': p.queryParameters['state']!, 'code': 'c1'}).ignore();
      },
      google: MockClient((request) async {
        expect(request.url.host, 'oauth2.googleapis.com');
        sent = request.bodyFields;
        return http.Response(jsonEncode({'id_token': 'token'}), 200);
      }),
    ).credential();

    expect((credential! as OAuthCredential).idToken, 'token');
    expect(page.host, 'accounts.google.com');
    expect(sent['code'], 'c1');
    expect(sent['redirect_uri'], startsWith('http://127.0.0.1:'));
    // Google checks that who asks for the token is who opened the page.
    expect(
      page.queryParameters['code_challenge'],
      base64Url
          .encode(sha256.convert(ascii.encode(sent['code_verifier']!)).bytes)
          .replaceAll('=', ''),
    );
  });

  test('an answer to a question that was not asked is ignored', () async {
    late int status;
    final credential = await signIn((p) async {
      status = await visit(p, {'state': 'made up', 'code': 'c1'});
    }, patience: const Duration(milliseconds: 300)).credential();
    expect(status, HttpStatus.notFound);
    expect(credential, isNull);
  });

  test('saying no on the page is not an error', () async {
    final credential = await signIn((p) async {
      visit(p, {
        'state': p.queryParameters['state']!,
        'error': 'access_denied',
      }).ignore();
    }).credential();
    expect(credential, isNull);
  });

  test('a refusal by Google is said in words', () async {
    expect(
      signIn((p) async {
        visit(p, {'state': p.queryParameters['state']!, 'code': 'c'}).ignore();
      }).credential(),
      throwsA(isA<AuthFailure>()),
    );
  });

  test('a build without a Google client has no Google sign-in', () {
    expect(GoogleSignInPage.fromBuild(), isNull);
  });
}
