import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:digital_munshi/cache/chat/chat_store.dart';
import 'package:digital_munshi/components/app_sheet.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/helpers/app_platform.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/providers/business_provider/business_provider.dart';
import 'package:digital_munshi/providers/chat_provider/chat_provider.dart';
import 'package:digital_munshi/services/chat_backup/chat_backup.dart';
import 'package:digital_munshi/views/chat_views/chat_backup_view.dart';
import 'package:digital_munshi/views/chat_views/chat_storage_view.dart';
import 'package:digital_munshi/views/chat_views/components/call_entry.dart';
import 'package:digital_munshi/views/chat_views/components/chat_common.dart';
import 'package:digital_munshi/views/chat_views/components/chat_sheets.dart';

/// The Chats tab: every conversation, across all businesses.
class ChatsView extends ConsumerStatefulWidget {
  /// The chat shown beside the list (the Windows app).
  final String? openChatId;
  const ChatsView({super.key, this.openChatId});

  @override
  ConsumerState<ChatsView> createState() => _ChatsViewState();
}

class _ChatsViewState extends ConsumerState<ChatsView> {
  String _query = '';

  Future<void> _newChat() async {
    final pick = await showNewChatSheet(context);
    if (pick == null || !mounted) return;
    await openChatWith(
      context,
      ref,
      otherId: pick.uid,
      businessId: pick.businessId,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final me = ref.watch(myUidProvider);
    final chatsAsync = ref.watch(chatsProvider);
    final unread = ref.watch(chatUnreadCountProvider);
    final q = _query.toLowerCase();
    final chats = (chatsAsync.value ?? const <ChatThread>[])
        .where(
          (c) =>
              q.isEmpty ||
              chatNameOf(ref, c.otherId(me)).toLowerCase().contains(q),
        )
        .toList();
    // Messages on this phone containing the search.
    final hits = q.length < 2
        ? const <ChatSearchHit>[]
        : ref.watch(chatSearchProvider(q)).value ?? const <ChatSearchHit>[];

    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'chats_new',
        onPressed: _newChat,
        backgroundColor: theme.colorScheme.primary,
        foregroundColor: theme.colorScheme.onPrimary,
        icon: const Icon(Icons.edit_square),
        label: const Text(
          'New chat',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
              child: Row(
                children: [
                  // The Windows app has them above the page and in its menu.
                  if (isPhoneApp) ...[
                    const Text(
                      'Chats',
                      style: TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.8,
                      ),
                    ),
                    const SizedBox(width: 10),
                    if (unread > 0) _CountPill(count: unread),
                  ],
                  const Spacer(),
                  IconButton(
                    tooltip: chatStorageTitle,
                    icon: const Icon(Icons.data_usage_rounded),
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const ChatStorageView(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
              child: TextField(
                onChanged: (v) => setState(() => _query = v.trim()),
                decoration: const InputDecoration(
                  hintText: 'Search',
                  prefixIcon: Icon(Icons.search_rounded),
                  isDense: true,
                ),
              ),
            ),
          ),
          if (_query.isEmpty && ChatBackup.supported)
            SliverToBoxAdapter(child: _RestoreOffer(uid: me)),
          if (chatsAsync.isLoading && !chatsAsync.hasValue)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: CircularProgressIndicator()),
            )
          else if (chats.isEmpty && hits.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _query.isEmpty
                  ? _EmptyChats(onNewChat: _newChat)
                  : const Center(child: Text('No chats match your search')),
            )
          else ...[
            SliverPadding(
              padding: EdgeInsets.fromLTRB(8, 4, 8, hits.isEmpty ? 110 : 4),
              sliver: SliverList.builder(
                itemCount: chats.length,
                itemBuilder: (context, i) => _ChatTile(
                  chat: chats[i],
                  me: me,
                  open: chats[i].id == widget.openChatId,
                ),
              ),
            ),
            if (hits.isNotEmpty) ...[
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(24, 12, 24, 4),
                  child: Text(
                    'Messages',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 110),
                sliver: SliverList.builder(
                  itemCount: hits.length,
                  itemBuilder: (context, i) =>
                      _MessageHit(hit: hits[i], me: me, query: _query),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// "Restore chat history" from a Google Drive backup: on a new phone (or
/// after reinstalling), until it's done or turned down.
class _RestoreOffer extends StatefulWidget {
  final String uid;
  const _RestoreOffer({required this.uid});

  @override
  State<_RestoreOffer> createState() => _RestoreOfferState();
}

class _RestoreOfferState extends State<_RestoreOffer> {
  final _backup = ChatBackup.instance;
  bool _show = false;

  @override
  void initState() {
    super.initState();
    _backup.settings.addListener(_check);
    _check();
  }

  @override
  void didUpdateWidget(_RestoreOffer old) {
    super.didUpdateWidget(old);
    if (old.uid != widget.uid) _check();
  }

  @override
  void dispose() {
    _backup.settings.removeListener(_check);
    super.dispose();
  }

  Future<void> _check() async {
    if (widget.uid.isEmpty) return;
    final show = await _backup.shouldOfferRestore(widget.uid);
    if (mounted && show != _show) setState(() => _show = show);
  }

  Future<void> _dismiss() async {
    setState(() => _show = false);
    if (_backup.settings.value.restore == RestoreStage.offered) {
      return; // waiting in Chat backup: restore or skip there
    }
    await _backup.dismissRestoreOffer(widget.uid);
  }

  @override
  Widget build(BuildContext context) {
    if (!_show) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.restore_rounded, color: cs.primary),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Restore chat history',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Backed up your chats to Google Drive before? Bring them back '
              'to this phone.',
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(onPressed: _dismiss, child: const Text('Not now')),
                FilledButton(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const ChatBackupView(restore: true),
                    ),
                  ),
                  child: const Text('Restore'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ChatTile extends ConsumerWidget {
  final ChatThread chat;
  final String me;

  /// Shown beside the list.
  final bool open;
  const _ChatTile({required this.chat, required this.me, this.open = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final other = chat.otherId(me);
    final name = chatNameOf(ref, other);
    final unread = chat.unreadFor(me);
    final muted = chat.isMutedFor(me);
    final preview = chat.lastMessage;
    final previewAt = chat.lastMessageAt;
    final accent = isGlass(theme)
        ? const Color(0xFF0A84FF)
        : theme.colorScheme.primary;
    final faint = theme.colorScheme.onSurface.withValues(alpha: 0.55);

    final businesses = ref.watch(businessProvider).value ?? const [];
    final via = businesses.where((b) => b.id == chat.businessId).firstOrNull;

    String previewText;
    IconData? previewIcon;
    Color? previewIconColor;
    if (preview == null) {
      previewText = chat.archived
          ? 'Archived'
          : via == null
          ? 'Say hello'
          : 'Say hello • ${via.name}';
    } else if (preview.type == ChatMessageType.call && !preview.deleted) {
      // Worded from my side: "Outgoing call · 3:12", "Missed voice call".
      final mine = preview.senderId == me;
      final call = preview.call;
      previewText = call?.labelFor(mine: mine) ?? preview.text;
      final missed = call?.missedFor(mine: mine) ?? false;
      previewIcon = callEntryIcon(call, mine: mine);
      if (missed) previewIconColor = Colors.redAccent;
    } else if (preview.type == ChatMessageType.system) {
      // Worded here, so my own notes read "You ...".
      final who = preview.senderId == me ? 'You' : name;
      if (preview.event == ChatEvent.missed) {
        final n = preview.days ?? 0;
        previewText =
            '$n ${n == 1 ? 'message' : 'messages'} disappeared before '
            'reaching $thisDevice';
        previewIcon = Icons.history_toggle_off_rounded;
      } else if (preview.event == ChatEvent.retention && preview.days != null) {
        previewText = retentionEventText(who, preview.days!);
        previewIcon = Icons.timer_outlined;
      } else {
        previewText = preview.text;
        previewIcon = Icons.timer_outlined;
      }
    } else {
      final mine = preview.senderId == me;
      previewText = '${mine ? 'You: ' : ''}${preview.text}';
      if (preview.deleted) previewIcon = Icons.block_rounded;
      if (preview.type == ChatMessageType.product && !preview.deleted) {
        previewIcon = Icons.inventory_2_outlined;
      }
      if (preview.type == ChatMessageType.image && !preview.deleted) {
        previewIcon = Icons.photo_outlined;
      }
      if (preview.type == ChatMessageType.voice && !preview.deleted) {
        previewIcon = Icons.mic_rounded;
      }
      if (preview.type == ChatMessageType.video && !preview.deleted) {
        previewIcon = Icons.videocam_outlined;
      }
      if (preview.type == ChatMessageType.file && !preview.deleted) {
        previewIcon = Icons.description_outlined;
      }
    }

    final tile = InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: () => showChat(context, chatId: chat.id, otherId: other),
      onLongPress: () => _showTileMenu(context, ref),
      onSecondaryTap: () => _showTileMenu(context, ref),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            ChatAvatar(
              uid: other,
              size: 52,
              ring: unread > 0,
              showPresence: !chat.isBlocked,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          name.isEmpty ? '…' : name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: unread > 0
                                ? FontWeight.w900
                                : FontWeight.w700,
                          ),
                        ),
                      ),
                      if (previewAt != null)
                        Text(
                          chatListTime(previewAt),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: unread > 0
                                ? FontWeight.w800
                                : FontWeight.w500,
                            color: unread > 0 ? accent : faint,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      if (previewIcon != null) ...[
                        Icon(
                          previewIcon,
                          size: 15,
                          color: previewIconColor ?? faint,
                        ),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: TypingGate(
                          stamp: chat.isBlocked ? null : chat.typing[other],
                          builder: (context, typing) => typing
                              ? Row(
                                  children: [
                                    Text(
                                      'typing',
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                        color: accent,
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: TypingDots(
                                        color: accent,
                                        size: 4.5,
                                      ),
                                    ),
                                  ],
                                )
                              : Text(
                                  previewText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontStyle: preview?.deleted == true
                                        ? FontStyle.italic
                                        : FontStyle.normal,
                                    fontWeight: unread > 0
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                    color: unread > 0
                                        ? theme.colorScheme.onSurface
                                              .withValues(alpha: 0.9)
                                        : faint,
                                  ),
                                ),
                        ),
                      ),
                      if (chat.archived) ...[
                        const SizedBox(width: 6),
                        Icon(Icons.archive_outlined, size: 16, color: faint),
                      ],
                      if (chat.isBlockedBy(me) && !chat.archived) ...[
                        const SizedBox(width: 6),
                        Icon(Icons.block_rounded, size: 16, color: faint),
                      ],
                      if (muted && !chat.archived) ...[
                        const SizedBox(width: 6),
                        Icon(
                          Icons.notifications_off_outlined,
                          size: 16,
                          color: faint,
                        ),
                      ],
                      if (unread > 0) ...[
                        const SizedBox(width: 8),
                        _CountPill(count: unread, muted: muted),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (!open) return tile;
    return Material(
      color: theme.colorScheme.onSurface.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(18),
      child: tile,
    );
  }

  Future<void> _showTileMenu(BuildContext context, WidgetRef ref) async {
    final service = ref.read(chatServiceProvider);
    if (chat.archived) {
      final ok = await confirmDeleteArchivedChat(context);
      if (ok == true) {
        service
            .deleteFromPhone(chat.id)
            .catchError((_) => AppToast.error("Couldn't delete the chat."));
      }
      return;
    }
    final muted = chat.isMutedFor(me);
    final choice = await showAppSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(
                muted
                    ? Icons.notifications_active_outlined
                    : Icons.notifications_off_outlined,
              ),
              title: Text(
                muted ? 'Unmute notifications' : 'Mute notifications',
              ),
              onTap: () => Navigator.pop(ctx, 'mute'),
            ),
            if (!chat.isBlocked)
              ListTile(
                leading: const Icon(Icons.timer_outlined),
                title: const Text('Disappearing messages'),
                subtitle: Text(retentionLabel(chat.retentionDays)),
                onTap: () => Navigator.pop(ctx, 'retention'),
              ),
            ListTile(
              leading: const Icon(Icons.block_rounded),
              title: Text(chat.isBlockedBy(me) ? 'Unblock' : 'Block'),
              onTap: () => Navigator.pop(ctx, 'block'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    if (choice == 'mute') {
      service
          .setMuted(chat.id, me, !muted)
          .catchError((_) => AppToast.error("Couldn't change that."));
    } else if (choice == 'block') {
      await toggleBlocked(context, ref, chat);
    } else if (choice == 'retention') {
      final days = await showRetentionSheet(context, chat.retentionDays);
      if (days == null || days == chat.retentionDays) return;
      service
          .setRetention(chat, me, days)
          .catchError((_) => AppToast.error("Couldn't change that."));
    }
  }
}

/// A message found by the search: who, what, when; opens the chat at it.
class _MessageHit extends ConsumerWidget {
  final ChatSearchHit hit;
  final String me;
  final String query;
  const _MessageHit({required this.hit, required this.me, required this.query});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final m = hit.message;
    final other = hit.chatId
        .split('_')
        .firstWhere((id) => id != me, orElse: () => me);
    final name = chatNameOf(ref, other);
    final faint = theme.colorScheme.onSurface.withValues(alpha: 0.55);
    final text = m.snippet.replaceAll(RegExp(r'\s+'), ' ').trim();
    // The match in bold.
    final at = text.toLowerCase().indexOf(query.toLowerCase());
    final from = at > 40 ? at - 30 : 0;
    final shown = from > 0 ? '…${text.substring(from)}' : text;
    final start = at < 0 ? -1 : at - from + (from > 0 ? 1 : 0);
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: () => showChat(
        context,
        chatId: hit.chatId,
        otherId: other,
        focusMessageId: m.id,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            ChatAvatar(uid: other, size: 44),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          name.isEmpty ? '…' : name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Text(
                        chatListTime(m.time),
                        style: TextStyle(fontSize: 12, color: faint),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text.rich(
                    TextSpan(
                      style: TextStyle(fontSize: 14, color: faint),
                      children: [
                        if (m.isMine(me)) const TextSpan(text: 'You: '),
                        if (start < 0)
                          TextSpan(text: shown)
                        else ...[
                          TextSpan(text: shown.substring(0, start)),
                          TextSpan(
                            text: shown.substring(
                              start,
                              (start + query.length).clamp(0, shown.length),
                            ),
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              color: theme.colorScheme.onSurface,
                            ),
                          ),
                          TextSpan(
                            text: shown.substring(
                              (start + query.length).clamp(0, shown.length),
                            ),
                          ),
                        ],
                      ],
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CountPill extends StatelessWidget {
  final int count;
  final bool muted;
  const _CountPill({required this.count, this.muted = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final glass = isGlass(theme);
    final bg = muted
        ? theme.colorScheme.onSurface.withValues(alpha: 0.25)
        : (glass ? const Color(0xFF0A84FF) : theme.colorScheme.primary);
    return Container(
      constraints: const BoxConstraints(minWidth: 22),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        textAlign: TextAlign.center,
        style: TextStyle(
          color: glass || muted ? Colors.white : theme.colorScheme.onPrimary,
          fontSize: 11.5,
          fontWeight: FontWeight.w900,
        ),
      ),
    );
  }
}

class _EmptyChats extends StatelessWidget {
  final VoidCallback onNewChat;
  const _EmptyChats({required this.onNewChat});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final glass = isGlass(theme);
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(40, 0, 40, 80),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: glass
                    ? glassAccentGradient
                    : LinearGradient(
                        colors: [
                          theme.colorScheme.primary,
                          theme.colorScheme.primary.withValues(alpha: 0.6),
                        ],
                      ),
              ),
              child: const Icon(
                Icons.forum_rounded,
                size: 44,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 22),
            const Text(
              'No conversations yet',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 8),
            Text(
              'Message anyone from your businesses: open Team and tap the '
              'chat button on their card, or start one here.',
              textAlign: TextAlign.center,
              style: TextStyle(
                height: 1.4,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
            const SizedBox(height: 22),
            OutlinedButton.icon(
              onPressed: onNewChat,
              icon: const Icon(Icons.edit_square, size: 18),
              label: const Text('Start a chat'),
            ),
          ],
        ),
      ),
    );
  }
}
