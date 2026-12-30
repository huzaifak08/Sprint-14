import 'dart:math';

import 'package:flutter/material.dart';
import 'package:digital_munshi/helpers/app_data.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:digital_munshi/web/pages/web_account_page.dart';
import 'package:digital_munshi/web/pages/web_home_page.dart';
import 'package:digital_munshi/web/pages/web_sign_in_page.dart';
import 'package:digital_munshi/web/web_address.dart';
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

/// The web version of the app, which the Windows app shows too. Null [auth]:
/// it couldn't start.
class WebApp extends StatelessWidget {
  final WebAuth? auth;

  /// What the browser's address asked for when the app started.
  final WebAddress address;

  /// Shown when it couldn't start.
  final String startFailure;

  /// The Windows app's button for new versions. A browser always has the
  /// newest one.
  final Widget? updateButton;
  const WebApp({
    super.key,
    required this.auth,
    this.address = const WebAddress(),
    this.startFailure =
        "$appName couldn't start. Check your internet connection and "
        'reload the page.',
    this.updateButton,
  });

  @override
  Widget build(BuildContext context) {
    final auth = this.auth;
    // Without a name, so the navigator leaves the browser's address alone.
    Route<void> home() => MaterialPageRoute(
      builder: (_) => auth == null
          ? _Cornered(button: updateButton, page: _StartFailed(startFailure))
          : _Session(auth: auth, address: address, updateButton: updateButton),
    );
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      navigatorKey: AppData.shared.navigatorKey,
      title: appName,
      theme: _theme,
      builder: (context, child) => GlassBackground(child: child!),
      onGenerateInitialRoutes: (_) => [home()],
      onGenerateRoute: (_) => home(),
    );
  }
}

/// Sign-in page or the signed-in part, following the session.
class _Session extends StatelessWidget {
  final WebAuth auth;
  final WebAddress address;
  final Widget? updateButton;
  const _Session({
    required this.auth,
    required this.address,
    required this.updateButton,
  });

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
        if (account != null && account.emailVerified) {
          return WebHomePage(
            auth: auth,
            account: account,
            address: address,
            updateButton: updateButton,
          );
        }
        return _Cornered(
          button: updateButton,
          page: account == null
              ? WebSignInPage(auth: auth)
              : WebAccountPage(auth: auth, account: account),
        );
      },
    );
  }
}

/// [page], which has no top bar, with [button] in the corner.
class _Cornered extends StatelessWidget {
  final Widget? button;
  final Widget page;
  const _Cornered({required this.button, required this.page});

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        page,
        if (button != null)
          Positioned(
            top: 16,
            right: 16,
            child: Material(type: MaterialType.transparency, child: button),
          ),
      ],
    );
  }
}

class _StartFailed extends StatelessWidget {
  final String text;
  const _StartFailed(this.text);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(text, textAlign: TextAlign.center),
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
