import 'dart:async';

import 'package:flutter/material.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/views/auth/widgets/auth_widgets.dart';
import 'package:digital_munshi/web/pages/web_auth_panel.dart';
import 'package:digital_munshi/web/web_auth.dart';

/// For accounts whose email isn't verified yet: the server refuses them all
/// data, as on the phone. Goes on by itself once it's verified.
class WebAccountPage extends StatefulWidget {
  final WebAuth auth;
  final WebAccount account;
  const WebAccountPage({super.key, required this.auth, required this.account});

  @override
  State<WebAccountPage> createState() => _WebAccountPageState();
}

class _WebAccountPageState extends State<WebAccountPage> {
  static const _checkEvery = Duration(seconds: 5);
  static const _resendAfter = Duration(seconds: 60);

  late final AppLifecycleListener _lifecycle;
  Timer? _checks;
  Timer? _resendWait;

  bool _checking = false;

  /// The person asked, so the button shows it.
  bool _asked = false;
  bool _notYet = false;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _startChecks();
    // The link usually opens in another tab or program.
    _lifecycle = AppLifecycleListener(
      onShow: () {
        _startChecks();
        _check();
      },
      onHide: () => _checks?.cancel(),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _checks?.cancel();
    _resendWait?.cancel();
    super.dispose();
  }

  void _startChecks() {
    _checks?.cancel();
    _checks = Timer.periodic(_checkEvery, (_) => _check());
  }

  /// Once verified, the session changes and [WebApp] replaces this page.
  Future<void> _check({bool asked = false}) async {
    if (asked) setState(() => _asked = true);
    if (_checking) return;
    _checking = true;
    var verified = false;
    try {
      verified = await widget.auth.checkVerified();
    } catch (_) {
      // Shown the same way: not verified as far as we know.
    }
    _checking = false;
    if (!mounted || !_asked) return;
    setState(() {
      _asked = false;
      _notYet = !verified;
    });
  }

  Future<void> _resend() async {
    setState(() => _sending = true);
    try {
      await widget.auth.resendVerification();
      AppToast.success('Verification email sent');
      _resendWait = Timer(_resendAfter, () {
        if (mounted) setState(() => _resendWait = null);
      });
    } catch (e) {
      AppToast.error(e);
    }
    if (mounted) setState(() => _sending = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return WebAuthPanel(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AuthHeader(
            title: 'Verify your email',
            subtitle: 'One last step',
          ),
          const SizedBox(height: 28),
          Text.rich(
            TextSpan(
              children: [
                const TextSpan(text: 'We sent a link to '),
                TextSpan(
                  text: widget.account.email,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const TextSpan(
                  text:
                      '. Open it, then come back here. This page goes on by '
                      'itself.',
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'No email? Look in your spam folder too.',
            style: TextStyle(color: theme.hintColor),
          ),
          const SizedBox(height: 28),
          if (_notYet)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: Text('Not verified yet. Open the link, then try again.'),
            ),
          SizedBox(
            height: 52,
            child: FilledButton(
              onPressed: _asked ? null : () => _check(asked: true),
              child: Text(_asked ? 'Checking…' : "I've verified it"),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 52,
            child: OutlinedButton(
              onPressed: _sending || _resendWait != null ? null : _resend,
              child: Text(
                _resendWait != null
                    ? 'Sent. You can send another in a minute'
                    : 'Send the email again',
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextButton.icon(
            onPressed: widget.auth.signOut,
            icon: const Icon(Icons.logout_rounded, size: 20),
            label: const Text('Sign out'),
          ),
        ],
      ),
    );
  }
}
