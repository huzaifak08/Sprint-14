import 'dart:math';

import 'package:flutter/material.dart';
import 'package:digital_munshi/helpers/app_data.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:digital_munshi/web/pages/web_account_page.dart';
import 'package:digital_munshi/web/pages/web_home_page.dart';
import 'package:digital_munshi/web/pages/web_sign_in_page.dart';
import 'package:digital_munshi/web/web_auth.dart';

/// The Glass theme, with solid menus, drawer and date picker: on web nothing
/// blurs the page behind them, so its text would show through.
final _theme = glassTheme.copyWith(
  // Some forms make this half see-through, which turned its white into grey.
  colorScheme: glassTheme.colorScheme.copyWith(
    surfaceContainerHighest: const Color(0xFF34343C),
  ),
  menuTheme: const MenuThemeData(
    style: MenuStyle(
      backgroundColor: WidgetStatePropertyAll(_solid),
      surfaceTintColor: WidgetStatePropertyAll(Colors.transparent),
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(14)),
          side: BorderSide(color: Color(0x24FFFFFF)),
        ),
      ),
    ),
  ),
  drawerTheme: const DrawerThemeData(backgroundColor: _solid),
  datePickerTheme: glassTheme.datePickerTheme.copyWith(
    backgroundColor: _solid,
    rangePickerBackgroundColor: _solid,
    rangePickerHeaderBackgroundColor: _solid,
  ),
  pageTransitionsTheme: PageTransitionsTheme(
    builders: {
      for (final e in glassTheme.pageTransitionsTheme.builders.entries)
        e.key: _WebPageTransitions(e.value),
    },
  ),
);
const _solid = Color(0xFF1C1C22);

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
      theme: _theme,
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
            : account.emailVerified
            ? WebHomePage(auth: auth, account: account)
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

/// Pages the phone's screens open on top (a form from a list, say) become a
/// centred column instead of stretching over a wide window.
class _WebPageTransitions extends PageTransitionsBuilder {
  final PageTransitionsBuilder inner;
  const _WebPageTransitions(this.inner);

  static const _maxWidth = 760.0;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final media = MediaQuery.of(context);
    final width = min(media.size.width, _maxWidth);
    return inner.buildTransitions(
      route,
      context,
      animation,
      secondaryAnimation,
      route.isFirst
          ? child
          : Center(
              child: SizedBox(
                width: width,
                child: MediaQuery(
                  data: media.copyWith(size: Size(width, media.size.height)),
                  child: child,
                ),
              ),
            ),
    );
  }
}
