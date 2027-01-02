import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/views/auth/widgets/auth_widgets.dart';
import 'package:digital_munshi/views/auth/widgets/google_auth.dart'
    show AuthOrDivider, GoogleSignInButton;
import 'package:digital_munshi/web/pages/web_auth_panel.dart';
import 'package:digital_munshi/web/web_auth.dart';

/// Makes an account, with the same rules as on the phone. When it succeeds
/// the session changes and [WebApp] replaces this page.
class WebSignUpPage extends StatefulWidget {
  final WebAuth auth;
  final VoidCallback onSignIn;
  const WebSignUpPage({super.key, required this.auth, required this.onSignIn});

  @override
  State<WebSignUpPage> createState() => _WebSignUpPageState();
}

enum _Busy { no, email, google }

class _WebSignUpPageState extends State<WebSignUpPage> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _repeat = TextEditingController();
  final _emailFocus = FocusNode();
  final _passwordFocus = FocusNode();
  final _repeatFocus = FocusNode();
  bool _obscure = true;
  _Busy _busy = _Busy.no;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _repeat.dispose();
    _emailFocus.dispose();
    _passwordFocus.dispose();
    _repeatFocus.dispose();
    super.dispose();
  }

  Future<void> _run(_Busy kind, Future<void> Function() action) async {
    if (_busy != _Busy.no) return;
    setState(() {
      _busy = kind;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = _Busy.no);
    }
  }

  Future<void> _signUp() async {
    if (!_formKey.currentState!.validate()) return;
    await _run(_Busy.email, () async {
      // The password is used exactly as typed.
      await widget.auth.signUp(
        _name.text.trim(),
        _email.text.trim(),
        _password.text,
      );
      // Lets the browser offer to save the password.
      TextInput.finishAutofillContext();
    });
  }

  @override
  Widget build(BuildContext context) {
    final idle = _busy == _Busy.no;
    return WebAuthPanel(
      child: AutofillGroup(
        onDisposeAction: AutofillContextAction.cancel,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const AuthHeader(
                title: 'Create account',
                subtitle: 'Join $appName to keep your accounts in order',
              ),
              const SizedBox(height: 20),
              AuthTextField(
                label: 'Full name',
                controller: _name,
                hint: 'Enter your name',
                icon: Icons.person_outline_rounded,
                readOnly: !idle,
                textCapitalization: TextCapitalization.words,
                autofillHints: const [AutofillHints.name],
                onSubmitted: (_) => _emailFocus.requestFocus(),
                validator: validateFullName,
              ),
              AuthTextField(
                label: 'Email address',
                controller: _email,
                focusNode: _emailFocus,
                hint: 'yourname@mail.com',
                icon: Icons.alternate_email_rounded,
                readOnly: !idle,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [
                  AutofillHints.username,
                  AutofillHints.email,
                ],
                onSubmitted: (_) => _passwordFocus.requestFocus(),
                validator: validateEmail,
              ),
              AuthTextField(
                label: 'Password',
                controller: _password,
                focusNode: _passwordFocus,
                hint: 'At least 6 characters',
                icon: Icons.lock_outline_rounded,
                obscure: _obscure,
                readOnly: !idle,
                autofillHints: const [AutofillHints.newPassword],
                onSubmitted: (_) => _repeatFocus.requestFocus(),
                suffix: IconButton(
                  tooltip: _obscure ? 'Show password' : 'Hide password',
                  icon: Icon(
                    _obscure
                        ? Icons.visibility_rounded
                        : Icons.visibility_off_rounded,
                  ),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
                validator: validateNewPassword,
              ),
              AuthTextField(
                label: 'Confirm password',
                controller: _repeat,
                focusNode: _repeatFocus,
                hint: 'Repeat your password',
                icon: Icons.lock_reset_rounded,
                obscure: _obscure,
                readOnly: !idle,
                textInputAction: TextInputAction.done,
                autofillHints: const [AutofillHints.newPassword],
                onSubmitted: (_) => _signUp(),
                validator: (v) =>
                    v != _password.text ? 'Passwords do not match' : null,
              ),
              const SizedBox(height: 12),
              if (_error != null) WebAuthError(_error!),
              AuthPrimaryButton(
                label: 'CREATE ACCOUNT',
                loading: _busy == _Busy.email,
                onPressed: idle ? _signUp : null,
              ),
              if (widget.auth.canUseGoogle) ...[
                const AuthOrDivider(),
                GoogleSignInButton(
                  loading: _busy == _Busy.google,
                  onPressed: idle
                      ? () => _run(_Busy.google, widget.auth.signInWithGoogle)
                      : null,
                ),
              ],
              const SizedBox(height: 12),
              WebAuthSwitch(
                question: 'Already have an account?',
                action: 'Sign in',
                onPressed: idle ? widget.onSignIn : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
