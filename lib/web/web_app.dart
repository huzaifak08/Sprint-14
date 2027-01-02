import 'dart:math';

import 'package:flutter/material.dart';
import 'package:digital_munshi/helpers/app_data.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/helpers/theme.dart';
import 'package:digital_munshi/web/pages/web_account_page.dart';
import 'package:digital_munshi/web/pages/web_home_page.dart';
import 'package:digital_munshi/web/pages/web_sign_in_page.dart';
import 'package:digital_munshi/web/pages/web_sign_up_page.dart';
import 'package:digital_munshi/web/web_address.dart';
import 'package:digital_munshi/web/web_auth.dart';
import 'package:digital_munshi/web/widgets/keep_typing.dart';

/// The phone app's dark theme. Not its Glass theme: that blurs and redraws
/// most of the window all the time, too slow in a big one.
final _theme = darkTheme.copyWith(
  // Cards and menus in the same grey as everything else; the ones made from
  // the seed colour are bluish.
  colorScheme: darkTheme.colorScheme.copyWith(
    surfaceContainerLow: const Color(0xFF1A1A1A),
    surfaceContainer: const Color(0xFF1F1F1F),
    surfaceContainerHigh: const Color(0xFF262626),
    surfaceContainerHighest: const Color(0xFF303030),
  ),
  pageTransitionsTheme: PageTransitionsTheme(
    builders: {
      for (final e in darkTheme.pageTransitionsTheme.builders.entries)
        e.key: _WebPageTransitions(e.value),
    },
  ),
);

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
      // Beside pages that are narrower than the window.
      builder: (context, child) => ColoredBox(
        color: _theme.scaffoldBackgroundColor,
        child: KeepTyping.isNeeded ? KeepTyping(child: child!) : child,
      ),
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
              ? _SignedOut(auth: auth)
              : WebAccountPage(auth: auth, account: account),
        );
      },
    );
  }
}

/// The sign-in page, or the one for a new account.
class _SignedOut extends StatefulWidget {
  final WebAuth auth;
  const _SignedOut({required this.auth});

  @override
  State<_SignedOut> createState() => _SignedOutState();
}

class _SignedOutState extends State<_SignedOut> {
  bool _newHere = false;

  void _switch() => setState(() => _newHere = !_newHere);

  @override
  Widget build(BuildContext context) => _newHere
      ? WebSignUpPage(auth: widget.auth, onSignIn: _switch)
      : WebSignInPage(auth: widget.auth, onSignUp: _switch);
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
