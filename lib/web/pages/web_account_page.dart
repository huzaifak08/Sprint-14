import 'package:flutter/material.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/views/auth/widgets/auth_widgets.dart';
import 'package:digital_munshi/web/pages/web_auth_panel.dart';
import 'package:digital_munshi/web/web_auth.dart';

/// Shows who is signed in. The dashboard takes its place in step 2 (see
/// docs/WEB_PLAN.md).
class WebAccountPage extends StatelessWidget {
  final WebAuth auth;
  final WebAccount account;
  const WebAccountPage({super.key, required this.auth, required this.account});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return WebAuthPanel(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const AuthHeader(title: "You're signed in", subtitle: appName),
          const SizedBox(height: 28),
          Text(
            account.name,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(account.email, style: TextStyle(color: theme.hintColor)),
          const SizedBox(height: 20),
          Text(
            account.emailVerified
                ? 'Your dashboard will appear here soon.'
                : "Your email isn't verified yet. Open the phone app to "
                      'verify it.',
          ),
          const SizedBox(height: 28),
          SizedBox(
            width: double.infinity,
            height: 52,
            child: OutlinedButton.icon(
              onPressed: auth.signOut,
              icon: const Icon(Icons.logout_rounded, size: 20),
              label: const Text('Sign out'),
            ),
          ),
        ],
      ),
    );
  }
}
