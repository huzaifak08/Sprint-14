import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/providers/auth_provider/auth_provider.dart';
import 'package:digital_munshi/services/auth_service.dart';
import 'package:digital_munshi/views/auth/widgets/auth_widgets.dart';
import 'package:digital_munshi/web/pages/web_auth_panel.dart';

class TrialSignInPage extends ConsumerStatefulWidget {
  const TrialSignInPage({super.key});

  @override
  ConsumerState<TrialSignInPage> createState() => _TrialSignInPageState();
}

class _TrialSignInPageState extends ConsumerState<TrialSignInPage> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _passwordFocus = FocusNode();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    if (_busy || !_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // The app then shows the home page in place of this one.
      await ref
          .read(authControllerProvider.notifier)
          .signIn(_email.text, _password.text);
    } on AuthFailure catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = "Couldn't sign in: $e");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final error = _error;
    return WebAuthPanel(
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(appName, style: theme.textTheme.headlineMedium),
            const SizedBox(height: 6),
            Text(
              'Windows trial. Sign in with your phone app account.',
              style: TextStyle(color: theme.hintColor),
            ),
            const SizedBox(height: 24),
            AuthTextField(
              label: 'Email address',
              controller: _email,
              hint: 'yourname@mail.com',
              icon: Icons.alternate_email_rounded,
              readOnly: _busy,
              onSubmitted: (_) => _passwordFocus.requestFocus(),
              validator: validateEmail,
            ),
            AuthTextField(
              label: 'Password',
              controller: _password,
              focusNode: _passwordFocus,
              hint: '••••••••',
              icon: Icons.lock_outline_rounded,
              obscure: true,
              readOnly: _busy,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _signIn(),
              validator: (v) =>
                  (v ?? '').isEmpty ? 'Password is required' : null,
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  error,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            AuthPrimaryButton(
              label: 'SIGN IN',
              loading: _busy,
              onPressed: _busy ? null : _signIn,
            ),
            const SizedBox(height: 20),
            Text(
              'Google sign-in is not in this trial. If you only use Google, '
              'set a password first: open Profile on the website.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.hintColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
