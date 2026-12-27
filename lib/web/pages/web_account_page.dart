import 'package:flutter/material.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/views/auth/widgets/auth_widgets.dart';
import 'package:digital_munshi/web/pages/web_auth_panel.dart';
import 'package:digital_munshi/web/web_auth.dart';

/// For accounts whose email isn't verified yet: the server refuses them all
/// data, as on the phone.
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
          const Text(
            "Your email isn't verified yet. Open the link in the email we sent "
            'you, or send a new one from the phone app.',
          ),
          const SizedBox(height: 28),
          _CheckButton(auth: auth),
          const SizedBox(height: 12),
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

class _CheckButton extends StatefulWidget {
  final WebAuth auth;
  const _CheckButton({required this.auth});

  @override
  State<_CheckButton> createState() => _CheckButtonState();
}

class _CheckButtonState extends State<_CheckButton> {
  bool _busy = false;
  bool _notYet = false;

  Future<void> _check() async {
    setState(() => _busy = true);
    var verified = false;
    try {
      verified = await widget.auth.checkVerified();
    } catch (_) {
      // Shown the same way: not verified as far as we know.
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _notYet = !verified;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_notYet)
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Text('Not verified yet. Open the link, then try again.'),
          ),
        SizedBox(
          height: 52,
          child: FilledButton(
            onPressed: _busy ? null : _check,
            child: Text(_busy ? 'Checking…' : "I've verified it"),
          ),
        ),
      ],
    );
  }
}
