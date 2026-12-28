import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:digital_munshi/cache/sync/cloud_loads.dart';
import 'package:digital_munshi/components/app_network_image.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/helpers/theme_widgets.dart';
import 'package:digital_munshi/models/user_model.dart';
import 'package:digital_munshi/providers/business_provider/business_provider.dart';
import 'package:digital_munshi/providers/current_user_provider/current_user_provider.dart';
import 'package:digital_munshi/providers/event_ledger_provider/event_ledger_provider.dart';
import 'package:digital_munshi/providers/ledger_provider/ledger_provider.dart';
import 'package:digital_munshi/services/auth_service.dart';
import 'package:digital_munshi/web/dashboard/web_panel.dart';
import 'package:digital_munshi/web/web_auth.dart';
import 'package:digital_munshi/web/web_photo.dart';
import 'package:digital_munshi/web/widgets/web_side_panel.dart';

// Loaded after the dashboard, like business_pages.dart.

/// The phone's My Profile. Deleting the account stays on the phone, which
/// also removes the chats and their backup.
class WebProfilePage extends ConsumerStatefulWidget {
  final WebAuth auth;
  final WebAccount account;
  const WebProfilePage({super.key, required this.auth, required this.account});

  @override
  ConsumerState<WebProfilePage> createState() => _WebProfilePageState();
}

class _WebProfilePageState extends ConsumerState<WebProfilePage> {
  bool _savingPhoto = false;
  bool _busy = false;

  Future<void> _changePhoto(UserModel user) async {
    final Uint8List bytes;
    final String type;
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1024,
        maxHeight: 1024,
        imageQuality: 80,
      );
      if (picked == null) return;
      bytes = await picked.readAsBytes();
      type = picked.mimeType ?? 'image/jpeg';
    } catch (_) {
      AppToast.error("Couldn't open that picture.");
      return;
    }
    if (!mounted) return;
    setState(() => _savingPhoto = true);
    try {
      final file = _photoFile(user);
      await file
          .putData(bytes, SettableMetadata(contentType: type))
          .timeout(const Duration(seconds: 40));
      final url = await file.getDownloadURL();
      if (!mounted) return;
      await ref.read(currentUserProvider.notifier).setUploadedPicture(url);
      ref.invalidate(storedPhotoProvider(user.uid));
    } catch (_) {
      AppToast.error("Couldn't upload the photo. Try again.");
    } finally {
      if (mounted) setState(() => _savingPhoto = false);
    }
  }

  /// The same place as the phone app's.
  Reference _photoFile(UserModel user) =>
      FirebaseStorage.instance.ref('users/${user.uid}/profile_pic.jpg');

  /// The file goes first: while it's there, it is shown.
  Future<void> _removePhoto(UserModel user) async {
    setState(() => _savingPhoto = true);
    try {
      try {
        await _photoFile(user).delete().timeout(const Duration(seconds: 20));
      } on FirebaseException catch (e) {
        if (e.code != 'object-not-found') rethrow;
      }
      if (!mounted) return;
      await ref.read(currentUserProvider.notifier).removeProfilePicture();
      ref.invalidate(storedPhotoProvider(user.uid));
    } catch (_) {
      AppToast.error("Couldn't remove the photo. Try again.");
    } finally {
      if (mounted) setState(() => _savingPhoto = false);
    }
  }

  void _editName(UserModel user) => showWebPanel<void>(
    context,
    title: 'Edit name',
    form: true,
    width: 420,
    builder: (_) => _NameForm(
      initial: user.name,
      onSave: ref.read(currentUserProvider.notifier).updateName,
    ),
  );

  /// Runs [action], then says [done] unless it returned false.
  Future<void> _run(Future<bool> Function() action, String done) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (await action()) AppToast.success(done);
    } on AuthFailure catch (e) {
      AppToast.error(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changePassword(String email) async {
    final send = await confirmWeb(
      context,
      title: 'Change password?',
      text:
          "We'll email a password reset link to $email. Open it to choose a "
          'new password.',
      action: 'Send link',
      destructive: false,
    );
    if (!send) return;
    await _run(() async {
      await widget.auth.resetPassword(email);
      return true;
    }, 'Reset link sent to $email');
  }

  Future<void> _setPassword(String email) async {
    final done = await showWebPanel<bool>(
      context,
      title: 'Set a password',
      form: true,
      width: 420,
      builder: (_) =>
          _PasswordForm(email: email, onSave: widget.auth.setPassword),
    );
    if (done ?? false) {
      AppToast.success('Password set. You can sign in with Google or email.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(currentUserProvider).value;
    if (user == null) return const SizedBox.shrink();
    final account = widget.account;
    final theme = Theme.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 32),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              _header(user),
              const _Activity(),
              _Group('Personal information', [
                _Row(
                  icon: Icons.person_outline_rounded,
                  label: 'Full name',
                  value: user.name.isEmpty ? 'Add your name' : user.name,
                  trailing: const Icon(Icons.edit_outlined, size: 20),
                  onTap: () => _editName(user),
                ),
                _Row(
                  icon: Icons.email_outlined,
                  label: account.emailVerified ? 'Email · verified' : 'Email',
                  value: account.email,
                  trailing: IconButton(
                    tooltip: 'Copy email',
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: account.email));
                      AppToast.success('Email copied');
                    },
                  ),
                ),
                _Row(
                  icon: Icons.calendar_month_outlined,
                  label: 'Member since',
                  value: DateFormat('d MMMM yyyy').format(user.createdAt),
                ),
              ]),
              _Group('Sign-in', [
                account.hasPassword
                    ? _Row(
                        icon: Icons.lock_reset_rounded,
                        label: 'Change password',
                        value: 'Get a reset link by email',
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: _busy
                            ? null
                            : () => _changePassword(account.email),
                      )
                    : _Row(
                        icon: Icons.password_rounded,
                        label: 'Set a password',
                        value: 'Also sign in with your email',
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: _busy ? null : () => _setPassword(account.email),
                      ),
                account.hasGoogle
                    ? _Row(
                        icon: Icons.account_circle_outlined,
                        label: 'Google',
                        value: 'Connected',
                        trailing: Icon(
                          Icons.check_circle_rounded,
                          color: positiveMoneyColor(theme),
                        ),
                      )
                    : _Row(
                        icon: Icons.account_circle_outlined,
                        label: 'Google',
                        value: 'Connect Google',
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: _busy
                            ? null
                            : () => _run(
                                widget.auth.connectGoogle,
                                'Google connected. You can sign in with either.',
                              ),
                      ),
              ]),
              Text(
                'To delete your account, open My Profile in the phone app.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: theme.hintColor),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(UserModel user) {
    final theme = Theme.of(context);
    final photo = ref.watch(myPhotoProvider);
    final name = user.name.trim().isEmpty ? 'User' : user.name.trim();
    return WebPanel(
      child: Row(
        spacing: 18,
        children: [
          Stack(
            alignment: Alignment.center,
            children: [
              AppNetworkImage(
                path: photo,
                size: 88,
                fallbackLetter: name.characters.first,
              ),
              if (_savingPhoto) const CircularProgressIndicator(),
            ],
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: _savingPhoto ? null : () => _changePhoto(user),
                      child: Text(
                        _savingPhoto
                            ? 'Saving…'
                            : photo == null
                            ? 'Add a photo'
                            : 'Change photo',
                      ),
                    ),
                    if (photo != null)
                      TextButton(
                        onPressed: _savingPhoto
                            ? null
                            : () => _removePhoto(user),
                        child: const Text('Remove photo'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// How much the person has in the app.
class _Activity extends ConsumerWidget {
  const _Activity();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Watching is what starts the downloads.
    final ledger = ref.watch(ledgerProvider).value?.length;
    final events = ref.watch(eventLedgerProvider).value?.length;
    final businesses = ref.watch(businessProvider).value?.length;
    return ValueListenableBuilder(
      valueListenable: CloudLoads.all,
      builder: (context, loads, _) {
        // Never a zero for something that isn't there yet.
        Widget stat(String label, int? count, String key) => Expanded(
          child: WebPanel(
            padding: const EdgeInsets.all(14),
            child: Column(
              children: [
                Text(
                  loads[key]?.loadedAt == null || count == null
                      ? '–'
                      : NumberFormat('#,##0').format(count),
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).hintColor,
                  ),
                ),
              ],
            ),
          ),
        );
        return Row(
          spacing: 10,
          children: [
            stat('Transactions', ledger, CloudLoads.ledger),
            stat('Events', events, CloudLoads.events),
            stat('Businesses', businesses, CloudLoads.businesses),
          ],
        );
      },
    );
  }
}

class _Group extends StatelessWidget {
  final String title;
  final List<Widget> rows;
  const _Group(this.title, this.rows);

  @override
  Widget build(BuildContext context) => WebPanel(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 4),
            child: Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          ...rows,
        ],
      ),
    ),
  );
}

class _Row extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Widget? trailing;
  final VoidCallback? onTap;
  const _Row({
    required this.icon,
    required this.label,
    required this.value,
    this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 18),
    leading: Icon(icon, size: 22),
    title: Text(
      label,
      style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor),
    ),
    subtitle: Text(
      value,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: Theme.of(context).colorScheme.onSurface,
      ),
    ),
    trailing: trailing,
    onTap: onTap,
  );
}

class _NameForm extends StatefulWidget {
  final String initial;
  final Future<void> Function(String name) onSave;
  const _NameForm({required this.initial, required this.onSave});

  @override
  State<_NameForm> createState() => _NameFormState();
}

class _NameFormState extends State<_NameForm> {
  late final _name = TextEditingController(text: widget.initial);
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    if (name.length < 2) {
      setState(() => _error = 'Enter at least 2 characters');
      return;
    }
    // The top bar shows when it's saved, as for everything else.
    widget.onSave(name);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        TextField(
          controller: _name,
          autofocus: true,
          maxLength: 40,
          textCapitalization: TextCapitalization.words,
          onSubmitted: (_) => _save(),
          decoration: InputDecoration(
            labelText: 'Full name',
            errorText: _error,
          ),
        ),
        SizedBox(
          height: 50,
          child: FilledButton(onPressed: _save, child: const Text('Save')),
        ),
      ],
    ),
  );
}

/// Adds email sign-in to an account that signed up with Google. Pops true
/// once it's set.
class _PasswordForm extends StatefulWidget {
  final String email;
  final Future<bool> Function(String password) onSave;
  const _PasswordForm({required this.email, required this.onSave});

  @override
  State<_PasswordForm> createState() => _PasswordFormState();
}

class _PasswordFormState extends State<_PasswordForm> {
  final _password = TextEditingController();
  final _again = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _again.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    // Same rules as on the phone; used exactly as typed.
    final password = _password.text;
    final problem = password.length < 6
        ? 'Use at least 6 characters'
        : password != _again.text
        ? 'Passwords do not match'
        : null;
    setState(() {
      _error = problem;
      _saving = problem == null;
    });
    if (problem != null) return;
    try {
      final done = await widget.onSave(password);
      if (!mounted) return;
      if (done) return Navigator.pop(context, true);
    } on AuthFailure catch (e) {
      if (!mounted) return;
      _error = e.message;
    }
    setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        Text(
          'Sign in with ${widget.email} and this password, or keep using '
          'Google.',
        ),
        TextField(
          controller: _password,
          autofocus: true,
          enabled: !_saving,
          obscureText: true,
          autofillHints: const [AutofillHints.newPassword],
          decoration: const InputDecoration(labelText: 'New password'),
        ),
        TextField(
          controller: _again,
          enabled: !_saving,
          obscureText: true,
          autofillHints: const [AutofillHints.newPassword],
          onSubmitted: (_) => _save(),
          decoration: InputDecoration(
            labelText: 'Confirm password',
            errorText: _error,
            errorMaxLines: 3,
          ),
        ),
        SizedBox(
          height: 50,
          child: FilledButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  )
                : const Text('Set password'),
          ),
        ),
      ],
    ),
  );
}
