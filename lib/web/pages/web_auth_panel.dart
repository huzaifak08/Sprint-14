import 'package:flutter/material.dart';

/// The card in the middle of the page that holds the sign-in and
/// account pages. Fills the width on phones.
class WebAuthPanel extends StatelessWidget {
  final Widget child;

  /// In the top right corner of the page.
  final Widget? corner;
  const WebAuthPanel({super.key, required this.child, this.corner});

  static const _radius = BorderRadius.all(Radius.circular(28));

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 520;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            if (corner != null)
              Align(
                alignment: Alignment.topRight,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: corner,
                ),
              ),
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: EdgeInsets.all(narrow ? 16 : 32),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: Material(
                      color: Theme.of(context).colorScheme.surface,
                      borderRadius: _radius,
                      child: Padding(
                        padding: EdgeInsets.all(narrow ? 22 : 36),
                        child: child,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Why signing in or up didn't work.
class WebAuthError extends StatelessWidget {
  final String message;
  const WebAuthError(this.message, {super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Semantics(
        liveRegion: true,
        child: Text(
          message,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ),
    );
  }
}

/// Goes from signing in to signing up, or back.
class WebAuthSwitch extends StatelessWidget {
  final String question;
  final String action;
  final VoidCallback? onPressed;
  const WebAuthSwitch({
    super.key,
    required this.question,
    required this.action,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(question),
          TextButton(onPressed: onPressed, child: Text(action)),
        ],
      ),
    );
  }
}
