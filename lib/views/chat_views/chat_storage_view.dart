import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:digital_munshi/components/app_sheet.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/helpers/app_platform.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/providers/chat_provider/chat_provider.dart';
import 'package:digital_munshi/services/chat_backup/chat_backup.dart';
import 'package:digital_munshi/services/chat_media.dart';
import 'package:digital_munshi/services/chat_voice_service.dart';
import 'package:digital_munshi/views/chat_views/chat_backup_view.dart';
import 'package:digital_munshi/views/chat_views/components/chat_common.dart';

/// The Windows app makes no backups.
String get chatStorageTitle =>
    ChatBackup.supported ? 'Chat storage and backup' : 'Chat storage';

/// Chat storage: when media downloads by itself, how much space each chat's
/// media takes on this phone, and freeing it (the messages stay).
class ChatStorageView extends ConsumerStatefulWidget {
  const ChatStorageView({super.key});

  @override
  ConsumerState<ChatStorageView> createState() => _ChatStorageViewState();
}

class _ChatStorageViewState extends ConsumerState<ChatStorageView> {
  Map<String, int>? _usage;
  int _loadedAt = -1;

  @override
  void initState() {
    super.initState();
    ChatAutoDownloadSettings.instance.load();
    ChatMedia.instance.revision.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    ChatMedia.instance.revision.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final rev = ChatMedia.instance.revision.value;
    if (rev == _loadedAt) return;
    _loadedAt = rev;
    final usage = await ChatMedia.instance.usage();
    if (mounted && rev == ChatMedia.instance.revision.value) {
      setState(() => _usage = usage);
    }
  }

  Future<void> _pickAuto(ChatMediaKind kind, String label) async {
    final current = ChatAutoDownloadSettings.instance.value.value[kind]!;
    final choice = await showAppSheet<AutoDownload>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                'Download $label automatically',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            for (final c in AutoDownload.values)
              ListTile(
                leading: Icon(
                  c == current
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded,
                  color: c == current
                      ? Theme.of(ctx).colorScheme.primary
                      : null,
                ),
                title: Text(c.label),
                onTap: () => Navigator.pop(ctx, c),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (choice != null) {
      await ChatAutoDownloadSettings.instance.set(kind, choice);
    }
  }

  Future<void> _freeUp({required String title, String? chatId}) async {
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(
          'Photos, voice messages, videos and documents are removed from '
          '$thisDevice. The messages stay, and media still on the server can '
          'be downloaded again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(ctx).colorScheme.error,
            ),
            child: const Text('Free up'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final ids = chatId == null ? (_usage?.keys.toList() ?? const []) : [chatId];
    for (final id in ids) {
      await ChatVoicePlayer.instance.stop(chatId: id);
      await ChatMedia.instance.removeChat(id);
    }
    AppToast.success('Space freed');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final me = ref.watch(myUidProvider);
    final chats = {
      for (final c in ref.watch(chatsProvider).value ?? const <ChatThread>[])
        c.id: c,
    };
    final usage = _usage;
    final rows = [
      for (final e in (usage ?? const <String, int>{}).entries)
        if (e.value > 0) (chat: chats[e.key], id: e.key, bytes: e.value),
    ]..sort((a, b) => b.bytes.compareTo(a.bytes));
    final total = rows.fold<int>(0, (s, r) => s + r.bytes);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.6);

    Widget header(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 6),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w800,
          color: theme.colorScheme.primary,
        ),
      ),
    );

    return Scaffold(
      appBar: AppBar(title: Text(chatStorageTitle)),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          if (ChatBackup.supported) ...[
            header('Backup'),
            ValueListenableBuilder<ChatBackupSettings>(
              valueListenable: ChatBackup.instance.settings,
              builder: (context, b, _) => ListTile(
                leading: const Icon(Icons.backup_outlined),
                title: const Text('Chat backup'),
                subtitle: Text(
                  !b.isSetUp
                      ? 'Off'
                      : 'Last backup: ${backupWhenLabel(b.lastAt)}',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const ChatBackupView()),
                ),
              ),
            ),
          ],
          header('Download automatically'),
          ValueListenableBuilder<Map<ChatMediaKind, AutoDownload>>(
            valueListenable: ChatAutoDownloadSettings.instance.value,
            builder: (context, settings, _) => Column(
              children: [
                for (final (kind, label, icon) in const [
                  (ChatMediaKind.photo, 'Photos', Icons.photo_outlined),
                  (ChatMediaKind.voice, 'Voice messages', Icons.mic_none),
                  (ChatMediaKind.video, 'Videos', Icons.videocam_outlined),
                  (
                    ChatMediaKind.document,
                    'Documents',
                    Icons.description_outlined,
                  ),
                ])
                  ListTile(
                    leading: Icon(icon),
                    title: Text(label),
                    subtitle: Text(settings[kind]!.label),
                    onTap: () => _pickAuto(kind, label.toLowerCase()),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
            child: Text(
              'Anything not downloaded shows a download button. Media is on '
              'the server for 30 days at most.',
              style: TextStyle(fontSize: 12.5, color: muted),
            ),
          ),
          header('Storage on $thisDevice'),
          ListTile(
            leading: const Icon(Icons.sd_storage_outlined),
            title: Text(
              usage == null ? 'Counting…' : fileSizeLabel(total),
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: const Text('Chat media'),
            trailing: total > 0
                ? TextButton(
                    onPressed: () =>
                        _freeUp(title: 'Free up space in all chats?'),
                    child: const Text('Free up space'),
                  )
                : null,
          ),
          if (usage != null && rows.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
              child: Text(
                'No chat media on $thisDevice yet.',
                style: TextStyle(color: muted),
              ),
            ),
          for (final r in rows)
            ListTile(
              leading: r.chat == null
                  ? const CircleAvatar(child: Icon(Icons.chat_outlined))
                  : ChatAvatar(uid: r.chat!.otherId(me), size: 40),
              title: Text(
                r.chat == null
                    ? 'Deleted chat'
                    : chatNameOf(ref, r.chat!.otherId(me)),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(fileSizeLabel(r.bytes)),
              trailing: const Icon(Icons.cleaning_services_outlined),
              onTap: () => _freeUp(
                title: r.chat == null
                    ? 'Free up this space?'
                    : 'Free up space in this chat?',
                chatId: r.id,
              ),
            ),
        ],
      ),
    );
  }
}
