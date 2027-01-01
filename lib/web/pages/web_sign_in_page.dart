import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:digital_munshi/components/app_sheet.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/views/auth/widgets/auth_widgets.dart';
import 'package:digital_munshi/views/auth/widgets/google_auth.dart'
    show AuthOrDivider, GoogleSignInButton;
import 'package:digital_munshi/web/desktop_extras.dart';
import 'package:digital_munshi/web/pages/web_auth_panel.dart';
import 'package:digital_munshi/web/web_auth.dart';
import 'package:digital_munshi/web/widgets/windows_download.dart';

/// Email/password and Google sign-in. When it succeeds the session changes
/// and [WebApp] replaces this page.
class WebSignInPage extends StatefulWidget {
  final WebAuth auth;
  const WebSignInPage({super.key, required this.auth});

  @override
  State<WebSignInPage> createState() => _WebSignInPageState();
}

enum _Busy { no, email, google }

class _WebSignInPageState extends State<WebSignInPage> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _passwordFocus = FocusNode();
  bool _obscure = true;
  _Busy _busy = _Busy.no;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _passwordFocus.dispose();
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

  Future<void> _signIn() async {
    if (!_formKey.currentState!.validate()) return;
    await _run(_Busy.email, () async {
      await widget.auth.signIn(_email.text, _password.text);
      // Lets the browser offer to save the password.
      TextInput.finishAutofillContext();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final idle = _busy == _Busy.no;
    return WebAuthPanel(
      corner: DesktopExtras.app == null ? const WindowsDownloadButton() : null,
      child: AutofillGroup(
        onDisposeAction: AutofillContextAction.cancel,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const AuthHeader(
                title: appName,
                subtitle: 'Sign in with your phone app account',
              ),
              const SizedBox(height: 20),
              AuthTextField(
                label: 'Email address',
                controller: _email,
                hint: 'yourname@mail.com',
                icon: Icons.alternate_email_rounded,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [
                  AutofillHints.username,
                  AutofillHints.email,
                ],
                readOnly: !idle,
                onSubmitted: (_) => _passwordFocus.requestFocus(),
                validator: validateEmail,
              ),
              AuthTextField(
                label: 'Password',
                controller: _password,
                focusNode: _passwordFocus,
                hint: '••••••••',
                icon: Icons.lock_outline_rounded,
                obscure: _obscure,
                readOnly: !idle,
                textInputAction: TextInputAction.done,
                autofillHints: const [AutofillHints.password],
                onSubmitted: (_) => _signIn(),
                suffix: IconButton(
                  tooltip: _obscure ? 'Show password' : 'Hide password',
                  icon: Icon(
                    _obscure
                        ? Icons.visibility_rounded
                        : Icons.visibility_off_rounded,
                  ),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
                validator: (v) =>
                    (v ?? '').isEmpty ? 'Password is required' : null,
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: idle
                      ? () => showAppDialog<void>(
                          context: context,
                          builder: (_) => _ResetPasswordDialog(
                            auth: widget.auth,
                            initialEmail: _email.text,
                          ),
                        )
                      : null,
                  child: const Text('Forgot password?'),
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      _error!,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                ),
              AuthPrimaryButton(
                label: 'SIGN IN',
                loading: _busy == _Busy.email,
                onPressed: idle ? _signIn : null,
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
              const SizedBox(height: 20),
              Text(
                widget.auth.canUseGoogle
                    ? 'New here? Create your account in the phone app first.'
                    : 'New here? Create your account in the phone app first. '
                          'If you use Google there, set a password on the '
                          'website, under Profile.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.hintColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ResetPasswordDialog extends StatefulWidget {
  final WebAuth auth;
  final String initialEmail;
  const _ResetPasswordDialog({required this.auth, required this.initialEmail});

  @override
  State<_ResetPasswordDialog> createState() => _ResetPasswordDialogState();
}

class _ResetPasswordDialogState extends State<_ResetPasswordDialog> {
  late final _email = TextEditingController(text: widget.initialEmail.trim());
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_sending) return;
    final email = _email.text.trim();
    final invalid = validateEmail(email);
    if (invalid != null) {
      setState(() => _error = invalid);
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.auth.resetPassword(email);
      if (!mounted) return;
      Navigator.pop(context);
      // Firebase doesn't reveal whether an account exists.
      AppToast.success(
        'If an account exists for $email, a reset link is on its way.',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Reset password'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              "Enter your account's email and we'll send a reset link.",
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _email,
              autofocus: true,
              enabled: !_sending,
              keyboardType: TextInputType.emailAddress,
              onSubmitted: (_) => _send(),
              decoration: InputDecoration(
                labelText: 'Email',
                errorText: _error,
                errorMaxLines: 3,
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _sending ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _sending ? null : _send,
          child: Text(_sending ? 'Sending…' : 'Send link'),
        ),
      ],
    );
  }
}
