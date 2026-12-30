import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:digital_munshi/components/app_sheet.dart';
import 'package:digital_munshi/helpers/app_assets.dart';
import 'package:digital_munshi/helpers/recent_emails.dart';
import 'package:digital_munshi/providers/auth_provider/auth_provider.dart';
import 'package:digital_munshi/services/auth_service.dart';
import 'package:digital_munshi/services/password_vault_service.dart';
import 'package:digital_munshi/services/post_auth_navigation.dart';
import 'package:digital_munshi/views/auth/verify_email_view.dart';

/// The whole "Continue with Google" flow, shared by sign-in and sign-up:
/// picks the account, signs in (or creates the account), asks for the
/// password when an existing account must be confirmed before Google is
/// linked to it, then opens the app. Backing out does nothing.
/// Throws [AuthFailure] for the caller to show.
Future<void> continueWithGoogle(BuildContext context, WidgetRef ref) async {
  final navigator = Navigator.of(context);
  final auth = ref.read(authControllerProvider.notifier);

  AuthResult? result;
  try {
    result = await auth.signInWithGoogle();
  } on GoogleLinkRequired catch (pending) {
    if (!context.mounted) return;
    result = await showAppDialog<AuthResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _LinkGoogleDialog(pending: pending),
    );
  }
  if (result == null || !context.mounted) return;

  final email = FirebaseAuth.instance.currentUser?.email;
  if (email != null) RecentEmails.remember(email);

  if (result == AuthResult.unverified) {
    navigator.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const VerifyEmailView()),
      (route) => false,
    );
  } else {
    await openSignedInHome(navigator, ref.read);
  }
}

/// "Continue with Google" button with the Google logo.
class GoogleSignInButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final bool loading;

  const GoogleSignInButton({super.key, this.onPressed, this.loading = false});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      width: double.infinity,
      height: 54,
      child: OutlinedButton(
        onPressed: loading ? null : onPressed,
        style: OutlinedButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          side: BorderSide(color: cs.outlineVariant),
          backgroundColor: cs.surface.withValues(alpha: 0.6),
          foregroundColor: cs.onSurface,
        ),
        child: loading
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              )
            : Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SvgPicture.asset(AppAssets.googleLogo, width: 20),
                  const SizedBox(width: 12),
                  const Text(
                    'Continue with Google',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
      ),
    );
  }
}

/// Thin line with "or" between the email form and Google.
class AuthOrDivider extends StatelessWidget {
  const AuthOrDivider({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final line = Expanded(
      child: Divider(color: theme.colorScheme.outlineVariant),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 20),
      child: Row(
        children: [
          line,
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text('or', style: TextStyle(color: theme.hintColor)),
          ),
          line,
        ],
      ),
    );
  }
}

/// Asks for the existing account's password, then links Google to it.
/// Pops the sign-in result, or null when cancelled.
class _LinkGoogleDialog extends ConsumerStatefulWidget {
  final GoogleLinkRequired pending;
  const _LinkGoogleDialog({required this.pending});

  @override
  ConsumerState<_LinkGoogleDialog> createState() => _LinkGoogleDialogState();
}

class _LinkGoogleDialogState extends ConsumerState<_LinkGoogleDialog> {
  final _password = TextEditingController();
  bool _obscure = true;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    if (_busy) return;
    if (_password.text.isEmpty) {
      setState(() => _error = 'Enter your password');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await ref
          .read(authControllerProvider.notifier)
          .linkGoogleWithPassword(widget.pending, _password.text);
      // The password just proved correct: offer to save it.
      unawaited(
        PasswordVault.offerToSave(widget.pending.email, _password.text),
      );
      if (mounted) Navigator.pop(context, result);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Connect Google'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'You already have an account for ${widget.pending.email}. Enter '
            'its password once, and you can use either Google or your '
            'password from now on.',
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _password,
            enabled: !_busy,
            autofocus: true,
            obscureText: _obscure,
            autofillHints: const [AutofillHints.password],
            onSubmitted: (_) => _connect(),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            decoration: InputDecoration(
              labelText: 'Password',
              errorText: _error,
              errorMaxLines: 3,
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                tooltip: _obscure ? 'Show password' : 'Hide password',
                icon: Icon(
                  _obscure
                      ? Icons.visibility_rounded
                      : Icons.visibility_off_rounded,
                ),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _connect,
          child: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Connect'),
        ),
      ],
    );
  }
}
