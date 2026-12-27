import 'package:flutter/material.dart';
import 'package:digital_munshi/helpers/app_data.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:digital_munshi/web/pages/web_account_page.dart';
import 'package:digital_munshi/web/pages/web_sign_in_page.dart';
import 'package:digital_munshi/web/web_auth.dart';

/// The web version of the app. Null [auth]: it couldn't start.
class WebApp extends StatelessWidget {
  final WebAuth? auth;
  const WebApp({super.key, required this.auth});

  @override
  Widget build(BuildContext context) {
    final auth = this.auth;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      navigatorKey: AppData.shared.navigatorKey,
      title: appName,
      theme: glassTheme,
      builder: (context, child) => GlassBackground(child: child!),
      home: auth == null ? const _StartFailed() : _Session(auth: auth),
    );
  }
}

/// Sign-in page or the signed-in part, following the session.
class _Session extends StatelessWidget {
  final WebAuth auth;
  const _Session({required this.auth});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([auth.ready, auth.account]),
      builder: (context, _) {
        if (!auth.ready.value) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        final account = auth.account.value;
        return account == null
            ? WebSignInPage(auth: auth)
            : WebAccountPage(auth: auth, account: account);
      },
    );
  }
}

class _StartFailed extends StatelessWidget {
  const _StartFailed();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            "$appName couldn't start. Check your internet connection and "
            'reload the page.',
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }
}
