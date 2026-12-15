import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:digital_munshi/components/app_sheet.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/providers/chat_provider/chat_provider.dart';
import 'package:digital_munshi/services/chat_backup/backup_crypto.dart';
import 'package:digital_munshi/services/chat_backup/backup_engine.dart';
import 'package:digital_munshi/services/chat_backup/chat_backup.dart';

/// "Last backup: today, 2:14 AM".
String backupWhenLabel(int? at) {
  if (at == null) return 'Never';
  final t = DateTime.fromMillisecondsSinceEpoch(at);
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(t.year, t.month, t.day);
  final clock = DateFormat('h:mm a').format(t);
  if (day == today) return 'Today, $clock';
  if (day == today.subtract(const Duration(days: 1))) {
    return 'Yesterday, $clock';
  }
  return '${DateFormat('d MMM y').format(t)}, $clock';
}

/// Chat backup: link Google Drive, protect the backup with a password or a
/// 64-digit key, then back up now or on a schedule.
class ChatBackupView extends ConsumerStatefulWidget {
  const ChatBackupView({super.key});

  @override
  ConsumerState<ChatBackupView> createState() => _ChatBackupViewState();
}

class _ChatBackupViewState extends ConsumerState<ChatBackupView> {
  bool _busy = false;
  final _backup = ChatBackup.instance;

  String get _uid => ref.read(myUidProvider);

  Future<void> _guard(Future<void> Function() work) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await work();
    } on ChatBackupError catch (e) {
      AppToast.error(e.message);
    } catch (_) {
      AppToast.error("That didn't work. Try again.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _link() => _guard(() async {
    if (!await _backup.linkDrive(_uid)) return;
    if (!mounted) return;
    await _protect();
  });

  /// Sets up the password or key: unlocks a backup already on Drive, or
  /// protects a new one.
  Future<void> _protect() async {
    final existing = await _backup.findExisting(_uid);
    if (!mounted) return;
    if (existing != null) {
      final secret = await _askSecret(existing);
      if (secret == null || !mounted) return;
      try {
        await _backup.setUp(
          _uid,
          secret: secret,
          isRecoveryKey: !existing.usesPassword,
          existing: existing,
        );
        AppToast.success('Backup unlocked');
      } on BackupKeyError {
        AppToast.error(
          existing.usesPassword
              ? "That password doesn't open this backup."
              : "That key doesn't open this backup.",
        );
      }
      return;
    }
    final choice = await showAppSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 0, 24, 4),
              child: Text(
                'Protect your backup',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                'Your chats are encrypted before they leave this phone. '
                "Only you can open the backup: we can't reset this for you.",
              ),
            ),
            ListTile(
              leading: const Icon(Icons.password_rounded),
              title: const Text('Use a password'),
              subtitle: const Text('At least 8 characters'),
              onTap: () => Navigator.pop(ctx, false),
            ),
            ListTile(
              leading: const Icon(Icons.key_rounded),
              title: const Text('Use a 64-digit key'),
              subtitle: const Text('Write it down and keep it safe'),
              onTap: () => Navigator.pop(ctx, true),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    final secret = choice ? await _newKey() : await _newPassword();
    if (secret == null || !mounted) return;
    await _backup.setUp(_uid, secret: secret, isRecoveryKey: choice);
    AppToast.success('Chat backup is on');
    // The first backup straight away (this already runs as busy).
    final store = ref.read(chatStoreProvider);
    if (store != null && mounted) {
      await _backup.backUpNow(_uid, store: store);
      AppToast.success('Chats backed up');
    }
  }

  Future<String?> _newPassword() => showAppDialog<String>(
    context: context,
    builder: (_) => const _PasswordDialog(),
  );

  Future<String?> _newKey() {
    final key = BackupCrypto.newRecoveryKey();
    return showAppDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _NewKeyDialog(digits: key),
    );
  }

  Future<String?> _askSecret(ExistingBackup existing) => showAppDialog<String>(
    context: context,
    builder: (_) => _UnlockDialog(existing: existing),
  );

  Future<void> _backUpNow() => _guard(() async {
    final store = ref.read(chatStoreProvider);
    if (store == null) return;
    await _backup.backUpNow(_uid, store: store);
    AppToast.success('Chats backed up');
  });

  Future<void> _pickFrequency(BackupFrequency current) async {
    final choice = await showAppSheet<BackupFrequency>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final f in BackupFrequency.values)
              ListTile(
                leading: Icon(
                  f == current
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded,
                  color: f == current
                      ? Theme.of(ctx).colorScheme.primary
                      : null,
                ),
                title: Text(f.label),
                onTap: () => Navigator.pop(ctx, f),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (choice != null) await _backup.setFrequency(_uid, choice);
  }

  Future<void> _turnOff() async {
    final choice = await showAppDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Turn off chat backup?'),
        content: const Text(
          'Backups stop on this phone. You can also delete the backup from '
          'Google Drive; then it can no longer be restored.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'keep'),
            child: const Text('Turn off'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'delete'),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(ctx).colorScheme.error,
            ),
            child: const Text('Turn off and delete'),
          ),
        ],
      ),
    );
    if (choice == null) return;
    await _guard(
      () => _backup.turnOff(_uid, deleteFromDrive: choice == 'delete'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.65);
    return Scaffold(
      appBar: AppBar(title: const Text('Chat backup')),
      body: ValueListenableBuilder<ChatBackupSettings>(
        valueListenable: _backup.settings,
        builder: (context, s, _) => ValueListenableBuilder<BackupProgress?>(
          valueListenable: _backup.progress,
          builder: (context, progress, _) {
            final running = progress != null;
            final children = <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Text(
                  'Back up your chats, photos, voice messages and documents '
                  "to your Google Drive. They're end-to-end encrypted: no "
                  'one else, not Google and not us, can read them.',
                  style: TextStyle(color: muted),
                ),
              ),
            ];
            if (!s.isLinked) {
              children.add(
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: FilledButton.icon(
                    onPressed: _busy ? null : _link,
                    icon: const Icon(Icons.add_to_drive_rounded),
                    label: const Text('Link Google Drive'),
                  ),
                ),
              );
            } else if (!s.isSetUp) {
              children.addAll([
                ListTile(
                  leading: const Icon(Icons.account_circle_outlined),
                  title: const Text('Google account'),
                  subtitle: Text(s.email!),
                  trailing: TextButton(
                    onPressed: _busy ? null : _link,
                    child: const Text('Change'),
                  ),
                ),
                if (s.lastError != null) _ErrorNote(s.lastError!),
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: FilledButton.icon(
                    onPressed: _busy ? null : () => _guard(_protect),
                    icon: const Icon(Icons.lock_outline_rounded),
                    label: const Text('Set up encryption'),
                  ),
                ),
              ]);
            } else {
              children.addAll([
                ListTile(
                  leading: const Icon(Icons.cloud_done_outlined),
                  title: Text('Last backup: ${backupWhenLabel(s.lastAt)}'),
                  subtitle: s.lastAt == null
                      ? null
                      : Text(
                          '${fileSizeLabel(s.lastBytes)} · '
                          '${s.lastMessages} messages',
                        ),
                ),
                if (s.lastError != null && !running) _ErrorNote(s.lastError!),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                  child: running
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            LinearProgressIndicator(
                              value: progress.total > 0
                                  ? progress.done / progress.total
                                  : null,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              progress.total > 0
                                  ? 'Backing up… ${fileSizeLabel(progress.done)} of ${fileSizeLabel(progress.total)}'
                                  : 'Preparing backup…',
                              style: TextStyle(color: muted),
                            ),
                          ],
                        )
                      : FilledButton.icon(
                          onPressed: _busy ? null : _backUpNow,
                          icon: const Icon(Icons.backup_outlined),
                          label: const Text('Back up now'),
                        ),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.account_circle_outlined),
                  title: const Text('Google account'),
                  subtitle: Text(s.email!),
                  trailing: TextButton(
                    onPressed: _busy || running ? null : _link,
                    child: const Text('Change'),
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.schedule_rounded),
                  title: const Text('Back up automatically'),
                  subtitle: Text(s.frequency.label),
                  onTap: () => _pickFrequency(s.frequency),
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.signal_cellular_alt_rounded),
                  title: const Text('Back up using mobile data'),
                  subtitle: const Text('Otherwise only on Wi-Fi'),
                  value: s.mobileData,
                  onChanged: (v) => _backup.setMobileData(_uid, v),
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.videocam_outlined),
                  title: const Text('Include videos'),
                  value: s.includeVideos,
                  onChanged: (v) => _backup.setIncludeVideos(_uid, v),
                ),
                ListTile(
                  leading: Icon(
                    s.header!.kdf.isPassword
                        ? Icons.password_rounded
                        : Icons.key_rounded,
                  ),
                  title: const Text('End-to-end encrypted'),
                  subtitle: Text(
                    s.header!.kdf.isPassword
                        ? 'Protected by your backup password'
                        : 'Protected by your 64-digit key',
                  ),
                ),
                ListTile(
                  leading: Icon(
                    Icons.cloud_off_outlined,
                    color: theme.colorScheme.error,
                  ),
                  title: Text(
                    'Turn off chat backup',
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                  onTap: _busy || running ? null : _turnOff,
                ),
              ]);
            }
            return ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                ...children,
                if (_busy && !running)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: Center(child: CircularProgressIndicator()),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ErrorNote extends StatelessWidget {
  final String text;
  const _ErrorNote(this.text);

  @override
  Widget build(BuildContext context) {
    final error = Theme.of(context).colorScheme.error;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, size: 18, color: error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: TextStyle(color: error)),
          ),
        ],
      ),
    );
  }
}

/// A new backup password, typed twice.
class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog();

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _a = TextEditingController();
  final _b = TextEditingController();
  String? _error;
  bool _hidden = true;

  @override
  void dispose() {
    _a.dispose();
    _b.dispose();
    super.dispose();
  }

  void _done() {
    if (_a.text.length < 8) {
      setState(() => _error = 'Use at least 8 characters.');
    } else if (_a.text != _b.text) {
      setState(() => _error = "The passwords don't match.");
    } else {
      Navigator.pop(context, _a.text);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Backup password'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            "You'll need it to restore your chats on a new phone. If you "
            "forget it, the backup can't be opened.",
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _a,
            obscureText: _hidden,
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'Password',
              suffixIcon: IconButton(
                icon: Icon(
                  _hidden
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
                onPressed: () => setState(() => _hidden = !_hidden),
              ),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _b,
            obscureText: _hidden,
            decoration: InputDecoration(
              labelText: 'Type it again',
              errorText: _error,
            ),
            onSubmitted: (_) => _done(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _done, child: const Text('Turn on')),
      ],
    );
  }
}

/// Shows a new 64-digit key to write down; continues once it's saved.
class _NewKeyDialog extends StatefulWidget {
  final String digits;
  const _NewKeyDialog({required this.digits});

  @override
  State<_NewKeyDialog> createState() => _NewKeyDialogState();
}

class _NewKeyDialogState extends State<_NewKeyDialog> {
  bool _saved = false;

  @override
  Widget build(BuildContext context) {
    final shown = BackupCrypto.formatRecoveryKey(widget.digits);
    return AlertDialog(
      title: const Text('Your 64-digit key'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            "Write it down. You'll need it to restore your chats on a new "
            "phone. If you lose it, the backup can't be opened.",
          ),
          const SizedBox(height: 12),
          SelectableText(
            shown,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 16,
              height: 1.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          TextButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: shown));
              AppToast.success('Copied');
            },
            icon: const Icon(Icons.copy_rounded, size: 18),
            label: const Text('Copy'),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _saved,
            onChanged: (v) => setState(() => _saved = v ?? false),
            title: const Text('I saved my key'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saved
              ? () => Navigator.pop(context, widget.digits)
              : null,
          child: const Text('Turn on'),
        ),
      ],
    );
  }
}

/// Asks for the password or key of a backup already on Drive.
class _UnlockDialog extends StatefulWidget {
  final ExistingBackup existing;
  const _UnlockDialog({required this.existing});

  @override
  State<_UnlockDialog> createState() => _UnlockDialogState();
}

class _UnlockDialogState extends State<_UnlockDialog> {
  final _c = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _done() {
    if (widget.existing.usesPassword) {
      if (_c.text.isEmpty) return;
      Navigator.pop(context, _c.text);
      return;
    }
    final digits = BackupCrypto.normalizeRecoveryKey(_c.text);
    if (digits == null) {
      setState(() => _error = 'Enter all 64 digits.');
      return;
    }
    Navigator.pop(context, digits);
  }

  @override
  Widget build(BuildContext context) {
    final password = widget.existing.usesPassword;
    return AlertDialog(
      title: const Text('Backup found'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'This Google Drive already has a chat backup for your account '
            '(${backupWhenLabel(widget.existing.updatedAt)}). Enter its '
            '${password ? 'password' : '64-digit key'} to keep backing up '
            'to it.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _c,
            autofocus: true,
            obscureText: password,
            keyboardType: password ? TextInputType.text : TextInputType.number,
            minLines: 1,
            maxLines: password ? 1 : 3,
            decoration: InputDecoration(
              labelText: password ? 'Password' : '64-digit key',
              errorText: _error,
            ),
            onSubmitted: (_) => _done(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _done, child: const Text('Unlock')),
      ],
    );
  }
}
