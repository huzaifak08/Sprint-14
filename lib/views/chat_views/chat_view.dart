import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/providers/business_provider/business_provider.dart';
import 'package:digital_munshi/providers/chat_provider/chat_provider.dart';
import 'package:digital_munshi/services/chat_service.dart';
import 'package:digital_munshi/views/chat_views/components/chat_common.dart';
import 'package:digital_munshi/views/chat_views/components/chat_composer.dart';
import 'package:digital_munshi/views/chat_views/components/chat_sheets.dart';
import 'package:digital_munshi/views/chat_views/components/message_widgets.dart';

/// A conversation with one person.
class ChatView extends ConsumerStatefulWidget {
  final String chatId;
  final String otherId;

  const ChatView({super.key, required this.chatId, required this.otherId});

  @override
  ConsumerState<ChatView> createState() => _ChatViewState();
}

/// A row of the message list: a message or a day separator.
sealed class _Row {}

class _DayRow extends _Row {
  final DateTime day;
  _DayRow(this.day);
}

class _MessageRow extends _Row {
  final ChatMessage message;
  final bool first;
  final bool last;
  final bool seen;
  _MessageRow(
    this.message, {
    required this.first,
    required this.last,
    required this.seen,
  });
}

class _ChatViewState extends ConsumerState<ChatView>
    with WidgetsBindingObserver {
  static const _pageSize = 40;
  int _limit = _pageSize;

  final _scroll = ScrollController();
  final _composer = ChatComposerController();
  final Map<String, GlobalKey> _keys = {};

  String? _highlightId;

  /// Shown while a bigger page loads (a new page is a new stream).
  List<ChatMessage> _lastMessages = const [];

  /// What was last marked read: newest message id and unread count. The
  /// server raises the count a moment after a message lands, so a count
  /// that appears after marking is marked again.
  String? _markedUpTo;

  String get _me => ref.read(myUidProvider);

  // "Typing": a stamp at most every [_typingEvery] while text changes,
  // removed after [_typingIdle] without a keystroke, on send, and on leave.
  static const _typingEvery = Duration(seconds: 3);
  static const _typingIdle = Duration(seconds: 4);
  DateTime? _typingSentAt;
  Timer? _typingStop;
  String _lastText = '';

  // Kept from initState: "stopped typing" is also sent from dispose, where
  // `ref` can no longer be used.
  late final ChatService _service;
  late final String _uid;

  @override
  void initState() {
    super.initState();
    ChatPresence.openChatId = widget.chatId;
    WidgetsBinding.instance.addObserver(this);
    _service = ref.read(chatServiceProvider);
    _uid = ref.read(myUidProvider);
    _composer.text.addListener(_onTextChanged);
  }

  void _onTextChanged() {
    final text = _composer.value;
    if (text == _lastText) return; // selection moves, focus changes
    _lastText = text;
    if (text.trim().isEmpty || _composer.editing != null) {
      _stopTyping();
      return;
    }
    final now = DateTime.now();
    final sent = _typingSentAt;
    if (sent == null || now.difference(sent) >= _typingEvery) {
      _typingSentAt = now;
      _service.setTyping(widget.chatId, _uid, true);
    }
    _typingStop?.cancel();
    _typingStop = Timer(_typingIdle, _stopTyping);
  }

  void _stopTyping() {
    _typingStop?.cancel();
    _typingStop = null;
    if (_typingSentAt == null) return;
    _typingSentAt = null;
    _service.setTyping(widget.chatId, _uid, false);
  }

  @override
  void dispose() {
    _stopTyping();
    if (ChatPresence.openChatId == widget.chatId) {
      ChatPresence.openChatId = null;
    }
    WidgetsBinding.instance.removeObserver(this);
    _scroll.dispose();
    _composer.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ChatPresence.openChatId = widget.chatId;
      _markedUpTo = null; // re-check on the next build
      setState(() {});
    } else if (state == AppLifecycleState.paused) {
      ChatPresence.openChatId = null;
      _stopTyping();
    }
  }

  /// Marks the chat read when something new from the other person shows.
  void _markReadIfNeeded(ChatThread chat, List<ChatMessage> messages) {
    final resumed =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    if (!resumed || messages.isEmpty) return;
    final me = _me;
    final mark = '${messages.last.id}:${chat.unreadFor(me)}';
    if (_markedUpTo == mark) return;
    final myRead = chat.seenBy(me);
    final theirs = messages.where((m) => !m.isMine(me) && !m.isPending);
    final hasNew =
        chat.unreadFor(me) > 0 ||
        (theirs.isNotEmpty &&
            (myRead == null || theirs.last.time.isAfter(myRead)));
    _markedUpTo = mark;
    if (!hasNew) return;
    ref.read(chatServiceProvider).markRead(chat.id, me).catchError((_) {});
  }

  List<_Row> _rows(ChatThread chat, List<ChatMessage> all) {
    final me = _me;
    final messages = all.where((m) => !m.hiddenFor.contains(me)).toList();

    // Instagram-style seen: the latest message the other person has read,
    // when it's one of mine.
    final otherRead = chat.seenBy(widget.otherId);
    String? seenId;
    if (otherRead != null) {
      for (final m in messages.reversed) {
        if (m.isSystem || m.isPending || m.createdAt == null) continue;
        if (!m.createdAt!.isAfter(otherRead)) {
          if (m.isMine(me)) seenId = m.id;
          break;
        }
      }
    }

    final rows = <_Row>[];
    DateTime? day;
    for (var i = 0; i < messages.length; i++) {
      final m = messages[i];
      final d = DateUtils.dateOnly(m.time);
      if (day == null || d != day) {
        rows.add(_DayRow(d));
        day = d;
      }
      bool sameRun(ChatMessage? o) =>
          o != null &&
          !o.isSystem &&
          !m.isSystem &&
          o.senderId == m.senderId &&
          DateUtils.isSameDay(o.time, m.time) &&
          (o.time.difference(m.time).inMinutes).abs() < 5;
      final prev = i > 0 ? messages[i - 1] : null;
      final next = i < messages.length - 1 ? messages[i + 1] : null;
      rows.add(
        _MessageRow(
          m,
          first: !sameRun(prev),
          last: !sameRun(next),
          seen: m.id == seenId,
        ),
      );
    }
    return rows;
  }

  // ------------------------------------------------------------ actions

  void _reply(ChatMessage m) {
    if (m.isDeleted || m.isSystem) return;
    _composer.startReply(ReplyRef.of(m));
  }

  void _send(ChatThread chat) {
    final text = _composer.value.trim();
    if (text.isEmpty) return;
    final service = ref.read(chatServiceProvider);
    final editing = _composer.editing;
    if (editing != null) {
      if (!editing.canEdit(_me, DateTime.now())) {
        AppToast.error('Messages can only be edited within an hour.');
        _composer.clear();
        return;
      }
      if (text != editing.text) {
        service
            .editMessage(chat.id, editing.id, text)
            .catchError((_) => AppToast.error("Couldn't edit that message."));
      }
      _composer.clear();
      return;
    }
    service.sendText(
      chat: chat,
      me: _me,
      text: text,
      replyTo: _composer.replyTo,
      onError: (_) => AppToast.error("A message couldn't be sent."),
    );
    _stopTyping();
    _composer.clear(keepFocus: true);
    _scrollToBottom();
  }

  void _scrollToBottom() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _jumpTo(String messageId) async {
    final ctx = _keys[messageId]?.currentContext;
    if (ctx == null) {
      AppToast.info('That message is no longer here.');
      return;
    }
    await Scrollable.ensureVisible(
      ctx,
      alignment: 0.4,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
    if (!mounted) return;
    setState(() => _highlightId = messageId);
    await Future.delayed(const Duration(milliseconds: 900));
    if (mounted && _highlightId == messageId) {
      setState(() => _highlightId = null);
    }
  }

  Future<void> _showActions(ChatThread chat, ChatMessage m) async {
    if (m.isSystem) return;
    final me = _me;
    final now = DateTime.now();
    final action = await showMessageActions(
      context,
      message: m,
      canReply: !m.isDeleted,
      canCopy: !m.isDeleted && m.text.isNotEmpty,
      canEdit: m.canEdit(me, now),
      editMinutesLeft:
          chatEditWindow.inMinutes - now.difference(m.time).inMinutes,
      canDeleteForEveryone: m.canDeleteForEveryone(me),
    );
    if (!mounted || action == null) return;
    final service = ref.read(chatServiceProvider);
    switch (action) {
      case MessageAction.reply:
        _reply(m);
      case MessageAction.copy:
        await Clipboard.setData(ClipboardData(text: m.text));
        AppToast.success('Copied');
      case MessageAction.edit:
        _composer.startEdit(m);
      case MessageAction.deleteForMe:
        service
            .deleteForMe(chat.id, m.id, me)
            .catchError((_) => AppToast.error("Couldn't delete it."));
      case MessageAction.deleteForEveryone:
        final ok = await confirmDeleteForEveryone(context);
        if (ok != true) return;
        service
            .deleteForEveryone(chat.id, m.id)
            .catchError((_) => AppToast.error("Couldn't delete it."));
    }
  }

  Future<void> _clearChat(ChatThread chat) async {
    final ok = await confirmClearChat(context);
    if (ok != true || !mounted) return;
    try {
      await ref.read(chatServiceProvider).clearChat(chat, _me);
      _lastMessages = const [];
      _keys.clear();
      AppToast.success('Chat cleared');
    } catch (_) {
      AppToast.error("Couldn't clear the chat. Check your connection.");
    }
  }

  Future<void> _pickProduct(ChatThread chat) async {
    final picked = await showProductPicker(context, otherId: widget.otherId);
    if (picked == null || !mounted) return;
    ref
        .read(chatServiceProvider)
        .sendProduct(
          chat: chat,
          me: _me,
          product: picked,
          onError: (_) => AppToast.error("The product couldn't be shared."),
        );
    _scrollToBottom();
  }

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final me = ref.watch(myUidProvider);
    final chat = ref.watch(chatThreadProvider(widget.chatId));
    final chatsLoaded = ref.watch(chatsProvider).hasValue;
    final name = chatNameOf(ref, widget.otherId);

    final businesses = ref.watch(businessProvider).value ?? const [];
    final businessName = businesses
        .where((b) => b.id == chat?.businessId)
        .firstOrNull
        ?.name;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        flexibleSpace: glassBarBlur(theme),
        title: Row(
          children: [
            ChatAvatar(uid: widget.otherId, size: 38, showPresence: true),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name.isEmpty ? 'Chat' : name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if (chat != null)
                    _HeaderStatus(
                      otherId: widget.otherId,
                      fallback: [
                        ?businessName,
                        retentionLabel(chat.retentionDays),
                      ].join('  •  '),
                    ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          if (chat != null)
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert_rounded),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              onSelected: (v) {
                final service = ref.read(chatServiceProvider);
                if (v == 'retention') {
                  showRetentionSheet(context, chat.retentionDays).then((days) {
                    if (days == null || days == chat.retentionDays) return;
                    service
                        .setRetention(chat, me, days)
                        .catchError(
                          (_) => AppToast.error("Couldn't change that."),
                        );
                  });
                } else if (v == 'mute') {
                  service
                      .setMuted(chat.id, me, !chat.isMutedFor(me))
                      .catchError(
                        (_) => AppToast.error("Couldn't change that."),
                      );
                } else if (v == 'clear') {
                  _clearChat(chat);
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: 'retention',
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.timer_outlined),
                    title: Text('Disappearing messages'),
                  ),
                ),
                PopupMenuItem(
                  value: 'mute',
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      chat.isMutedFor(me)
                          ? Icons.notifications_active_outlined
                          : Icons.notifications_off_outlined,
                    ),
                    title: Text(
                      chat.isMutedFor(me)
                          ? 'Unmute notifications'
                          : 'Mute notifications',
                    ),
                  ),
                ),
                const PopupMenuDivider(),
                PopupMenuItem(
                  value: 'clear',
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      Icons.delete_sweep_outlined,
                      color: theme.colorScheme.error,
                    ),
                    title: Text(
                      'Clear chat',
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
      body: chat == null
          ? (chatsLoaded
                ? const _ChatGone()
                : const Center(child: CircularProgressIndicator()))
          : _buildBody(theme, chat),
    );
  }

  Widget _buildBody(ThemeData theme, ChatThread chat) {
    final me = _me;
    final page = (chatId: chat.id, limit: _limit);
    final messagesAsync = ref.watch(chatMessagesProvider(page));
    final messages = messagesAsync.value ?? _lastMessages;
    _lastMessages = messages;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => mounted ? _markReadIfNeeded(chat, messages) : null,
    );
    final rows = _rows(chat, messages).reversed.toList();
    final hasMore = messages.length >= _limit;
    final nameOf = chatNameLookup(ref, me);

    return Column(
      children: [
        Expanded(
          child: messagesAsync.isLoading && messages.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : NotificationListener<ScrollNotification>(
                  onNotification: (n) {
                    if (hasMore &&
                        n.metrics.pixels >= n.metrics.maxScrollExtent - 400) {
                      setState(() => _limit += _pageSize);
                    }
                    return false;
                  },
                  child: ListView.builder(
                    controller: _scroll,
                    reverse: true,
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                    // Row 0 (bottom) is the typing bubble; the last row
                    // (top of the screen) explains retention.
                    itemCount: rows.length + 2,
                    itemBuilder: (context, i) {
                      if (i == 0) {
                        return TypingGate(
                          stamp: chat.typing[widget.otherId],
                          builder: (context, typing) => AnimatedSize(
                            duration: const Duration(milliseconds: 220),
                            curve: Curves.easeOut,
                            alignment: Alignment.bottomLeft,
                            child: typing
                                ? _TypingBubble(otherId: widget.otherId)
                                : const SizedBox(width: double.infinity),
                          ),
                        );
                      }
                      i -= 1;
                      if (i == rows.length) {
                        return Padding(
                          padding: const EdgeInsets.only(top: 8, bottom: 4),
                          child: hasMore
                              ? const Center(
                                  child: Padding(
                                    padding: EdgeInsets.all(12),
                                    child: SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    ),
                                  ),
                                )
                              : SystemNote(
                                  icon: Icons.lock_clock_outlined,
                                  text:
                                      'Messages disappear ${retentionLabel(chat.retentionDays)} '
                                      'after they are sent. Either of you can change this.',
                                ),
                        );
                      }
                      final row = rows[i];
                      return switch (row) {
                        _DayRow(:final day) => DayChip(day: day),
                        _MessageRow() => _buildMessage(chat, row, nameOf),
                      };
                    },
                  ),
                ),
        ),
        ChatComposer(
          controller: _composer,
          nameOf: nameOf,
          onSend: () => _send(chat),
          onAttachProduct: () => _pickProduct(chat),
        ),
      ],
    );
  }

  Widget _buildMessage(
    ChatThread chat,
    _MessageRow row,
    String Function(String) nameOf,
  ) {
    final m = row.message;
    final me = _me;
    if (m.isSystem) {
      final who = m.isMine(me) ? 'You' : nameOf(m.senderId);
      if (m.event == ChatEvent.cleared) {
        return SystemNote(
          icon: Icons.delete_sweep_outlined,
          text: '$who cleared the chat',
        );
      }
      return SystemNote(
        text:
            '$who set messages to disappear after ${retentionLabel(m.days ?? defaultChatRetentionDays)}',
      );
    }
    final mine = m.isMine(me);
    final key = _keys.putIfAbsent(m.id, () => GlobalKey());
    return Padding(
      key: key,
      padding: EdgeInsets.only(top: row.first ? 8 : 2),
      child: SwipeToReply(
        enabled: !m.isDeleted,
        onReply: () => _reply(m),
        child: Column(
          crossAxisAlignment: mine
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          children: [
            MessageBubble(
              message: m,
              mine: mine,
              firstInGroup: row.first,
              lastInGroup: row.last,
              nameOf: nameOf,
              highlighted: _highlightId == m.id,
              onLongPress: () => _showActions(chat, m),
              onQuoteTap: m.replyTo == null
                  ? null
                  : () => _jumpTo(m.replyTo!.messageId),
              onProductTap: m.product == null
                  ? null
                  : () async {
                      final ask = await showSharedProductSheet(
                        context,
                        m.product!,
                      );
                      if (ask == true) _reply(m);
                    },
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              child: row.seen
                  ? SeenAvatar(uid: widget.otherId)
                  : const SizedBox(width: 0, height: 0),
            ),
          ],
        ),
      ),
    );
  }
}

/// The chat was removed (the two no longer share a business).
class _ChatGone extends StatelessWidget {
  const _ChatGone();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.forum_outlined,
              size: 56,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.3),
            ),
            const SizedBox(height: 14),
            const Text(
              'This chat is no longer available',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            Text(
              "Chats are removed when you no longer share a business.",
              textAlign: TextAlign.center,
              style: TextStyle(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Second line of the chat header: "Online", "last seen …", or the
/// business and retention when presence is unknown. (Typing shows as a
/// bubble in the chat, not here.)
class _HeaderStatus extends ConsumerWidget {
  final String otherId;
  final String fallback;

  const _HeaderStatus({required this.otherId, required this.fallback});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final faint = theme.colorScheme.onSurface.withValues(alpha: 0.55);
    final style = TextStyle(fontSize: 12, fontWeight: FontWeight.w600);

    final presence = ref.watch(presenceProvider(otherId)).value;
    final label = presence == null ? '' : lastSeenLabel(presence);
    final online = label == 'Online';
    return Text(
      label.isEmpty ? fallback : label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style.copyWith(
        color: online ? onlineGreen : faint,
        fontWeight: online ? FontWeight.w700 : FontWeight.w500,
      ),
    );
  }
}

/// The other person's picture and a bubble of bouncing dots.
class _TypingBubble extends StatelessWidget {
  final String otherId;
  const _TypingBubble({required this.otherId});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = ChatColors.of(theme);
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          ChatAvatar(uid: otherId, size: 24),
          const SizedBox(width: 8),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.6, end: 1),
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutBack,
            builder: (context, s, child) => Transform.scale(
              scale: s,
              alignment: Alignment.bottomLeft,
              child: child,
            ),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              decoration: BoxDecoration(
                color: colors.theirs,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(20),
                  topRight: Radius.circular(20),
                  bottomRight: Radius.circular(20),
                  bottomLeft: Radius.circular(6),
                ),
                border: colors.theirsBorder == null
                    ? null
                    : Border.all(color: colors.theirsBorder!),
              ),
              child: TypingDots(color: colors.onTheirs.withValues(alpha: 0.6)),
            ),
          ),
        ],
      ),
    );
  }
}
