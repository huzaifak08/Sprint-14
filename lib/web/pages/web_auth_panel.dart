import 'package:flutter/material.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';

/// The glass card in the middle of the page that holds the sign-in and
/// account pages. Fills the width on phones.
class WebAuthPanel extends StatelessWidget {
  final Widget child;
  const WebAuthPanel({super.key, required this.child});

  static const _radius = BorderRadius.all(Radius.circular(28));

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 520;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.all(narrow ? 16 : 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: GlassPane(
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
    );
  }
}
