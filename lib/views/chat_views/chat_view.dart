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

  /// Scroll to this message and flash it (opened from a notification).
  final String? focusMessageId;

  const ChatView({
    super.key,
    required this.chatId,
    required this.otherId,
    this.focusMessageId,
  });

  @override
  ConsumerState<ChatView> createState() => _ChatViewState();
}

/// A row of the message list: a message or a day separator.
sealed class _Row {}

class _DayRow extends _Row {
  final DateTime day;
  _DayRow(this.day);
}

/// "12 New Messages", above the first message unread when the chat opened.
class _UnreadRow extends _Row {
  final int count;
  _UnreadRow(this.count);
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

  /// Loads the messages a page at a time; [_page] is what's loaded (null
  /// until the first answer).
  late final ChatMessagePager _pager;
  StreamSubscription<ChatMessages>? _pagerSub;
  ChatMessages? _page;

  /// This screen in [ChatPresence]; [_ChatViewState.build] keeps its
  /// "on top" flag current.
  late final ChatScreenEntry _entry;

  /// Redraws when the next loaded message disappears.
  Timer? _expiryTimer;
  DateTime? _nextExpiry;

  final _scroll = ScrollController();
  final _composer = ChatComposerController();
  final Map<String, GlobalKey> _keys = {};

  String? _highlightId;

  // ---- "New messages" divider, as in WhatsApp: worked out once when the
  // chat opens and kept until you send something or leave. New messages
  // arriving while you're here don't move it.
  bool _unreadFixed = false;
  String? _unreadAnchorId;
  int _unreadCount = 0;
  DateTime? _openedReadAt;
  final _unreadKey = GlobalKey();
  bool _openScrollDone = false;

  /// The first answer may come from this phone's cache, without the newest
  /// messages; wait for the server, or this long when offline.
  static const _settleAfter = Duration(seconds: 2);
  bool _settled = false;
  Timer? _settleTimer;

  /// A message to scroll to and flash once it has loaded.
  String? _pendingFocus;

  // ---- Scroll-down button: shown when scrolled up, counting messages
  // that arrived since.
  bool _away = false;
  DateTime? _awaySince;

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
    _entry = ChatPresence.enter(widget.chatId);
    ChatPresence.focusRequest.addListener(_onFocusRequest);
    _pendingFocus = widget.focusMessageId;
    _scroll.addListener(_onScroll);
    _settleTimer = Timer(_settleAfter, () {
      if (mounted) setState(() => _settled = true);
    });
    WidgetsBinding.instance.addObserver(this);
    _service = ref.read(chatServiceProvider);
    _uid = ref.read(myUidProvider);
    _composer.text.addListener(_onTextChanged);
    _pager = _service.pager(widget.chatId, pageSize: _pageSize);
    _page = _pager.current;
    _pagerSub = _pager.stream.listen((page) {
      if (mounted) setState(() => _page = page);
    });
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

  /// A notification for this chat was tapped while it's on top.
  void _onFocusRequest() {
    final focus = ChatPresence.focusRequest.value;
    if (focus == null || focus.chatId != widget.chatId || !_entry.isTop) {
      return;
    }
    ChatPresence.focusRequest.value = null;
    setState(() => _pendingFocus = focus.messageId);
  }

  void _onScroll() {
    final away = _scroll.offset > 320;
    if (away == _away) return;
    setState(() {
      _away = away;
      _awaySince = away ? (_awaySince ?? DateTime.now()) : null;
    });
  }

  @override
  void dispose() {
    _stopTyping();
    _settleTimer?.cancel();
    _expiryTimer?.cancel();
    _pagerSub?.cancel();
    _pager.dispose();
    ChatPresence.focusRequest.removeListener(_onFocusRequest);
    ChatPresence.leave(_entry);
    WidgetsBinding.instance.removeObserver(this);
    _scroll.dispose();
    _composer.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _markedUpTo = null; // re-check on the next build
      setState(() {});
    } else if (state == AppLifecycleState.paused) {
      _stopTyping();
    }
  }

  /// Marks the chat read when something new from the other person shows,
  /// while the chat is really on screen (app in front, nothing over it).
  void _markReadIfNeeded(ChatThread chat, List<ChatMessage> messages) {
    final resumed =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    if (!resumed || !_entry.isTop || messages.isEmpty) return;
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
      if (m.id == _unreadAnchorId) rows.add(_UnreadRow(_unreadCount));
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

  /// Redraws when the next of [messages] disappears, so it goes on time
  /// even if nothing else changes.
  void _scheduleExpiry(List<ChatMessage> messages, DateTime now) {
    DateTime? next;
    for (final m in messages) {
      final e = m.expireAt;
      if (e != null && (next == null || e.isBefore(next))) next = e;
    }
    if (next == _nextExpiry) return;
    _nextExpiry = next;
    _expiryTimer?.cancel();
    if (next == null) return;
    _expiryTimer = Timer(next.difference(now) + const Duration(seconds: 1), () {
      if (mounted) setState(() => _nextExpiry = null);
    });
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
    _dropUnreadDivider();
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

  /// Like WhatsApp: sending a message removes the "new messages" divider.
  void _dropUnreadDivider() {
    if (_unreadAnchorId != null) setState(() => _unreadAnchorId = null);
  }

  /// Works out the "new messages" divider once, when the chat opens.
  void _fixUnread(ChatThread chat, ChatMessages page) {
    if (_unreadFixed) return;
    final me = _me;
    final count = chat.unreadFor(me);
    final readAt = chat.seenBy(me);
    final visible = page.items
        .where((m) => !m.isSystem && !m.hiddenFor.contains(me))
        .toList();
    final unread = unreadSince(visible, me: me, readAt: readAt, count: count);
    final theirs = visible.where((m) => !m.isMine(me)).length;
    final ready =
        !page.fromCache || _settled || (count > 0 && unread.length >= count);
    if (!ready) return;
    // Never read and more unread than is loaded: load enough first.
    if (readAt == null && count > theirs && page.hasMore) {
      if (!page.loadingMore) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _pager.loadMore(count: count - theirs + _pageSize);
        });
      }
      return;
    }
    _unreadFixed = true;
    _openedReadAt = readAt;
    if (unread.isEmpty) return;
    _unreadAnchorId = unread.first.id;
    _unreadCount = unread.length;
  }

  /// After a build: open at the divider, or go to a requested message.
  void _afterBuild(ChatMessages page) {
    if (!mounted) return;
    final focus = _pendingFocus;
    if (focus != null) {
      if (page.fromCache && !_settled) return;
      if (page.items.any((m) => m.id == focus)) {
        _pendingFocus = null;
        _openScrollDone = true;
        _goToMessage(focus);
      } else if (page.hasMore) {
        _pager.loadMore();
      } else {
        _pendingFocus = null;
        AppToast.info('That message is no longer here.');
      }
      return;
    }
    if (!_openScrollDone && _unreadFixed) {
      _openScrollDone = true;
      if (_unreadAnchorId != null) {
        _awaySince = _openedReadAt ?? DateTime.now();
        // Divider near the top, the new messages under it.
        _reveal(_unreadKey, alignment: 0.92, animate: false);
      }
    }
  }

  /// Scrolls until [key]'s row is built, then brings it into view. Rows off
  /// screen aren't built, so it steps up from the bottom to find it.
  Future<bool> _reveal(
    GlobalKey key, {
    double alignment = 0.5,
    bool animate = true,
  }) async {
    for (var step = 0; step < 60; step++) {
      final ctx = key.currentContext;
      if (ctx != null && ctx.mounted) {
        await Scrollable.ensureVisible(
          ctx,
          alignment: alignment,
          duration: animate ? const Duration(milliseconds: 320) : Duration.zero,
          curve: Curves.easeOutCubic,
        );
        return true;
      }
      if (!_scroll.hasClients) return false;
      final p = _scroll.position;
      if (step == 0 && p.pixels > 0) {
        _scroll.jumpTo(0);
      } else {
        if (p.pixels >= p.maxScrollExtent) return false;
        _scroll.jumpTo(
          (p.pixels + p.viewportDimension * 0.8).clamp(0, p.maxScrollExtent),
        );
      }
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return false;
    }
    return false;
  }

  /// Scrolls to a message and flashes its row.
  Future<void> _goToMessage(String messageId) async {
    // Rows not drawn yet get their key when the search draws them.
    final key = _keys.putIfAbsent(messageId, GlobalKey.new);
    final found = await _reveal(key);
    if (!mounted) return;
    if (!found) {
      AppToast.info('That message is no longer here.');
      return;
    }
    setState(() => _highlightId = messageId);
    await Future.delayed(const Duration(milliseconds: 1600));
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
      await ref.read(chatServiceProvider).clearChat(chat.id);
      if (!mounted) return;
      setState(() {
        _unreadAnchorId = null;
        _keys.clear();
      });
      AppToast.success('Chat cleared');
    } catch (_) {
      AppToast.error(
        "Couldn't clear the chat. Check your connection and try again.",
      );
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
    _dropUnreadDivider();
    _scrollToBottom();
  }

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final me = ref.watch(myUidProvider);
    final chat = ref.watch(chatThreadProvider(widget.chatId));
    final chatsLoaded = ref.watch(chatsProvider.select((c) => c.hasValue));

    // On top unless another screen or sheet covers it (this rebuilds when
    // that changes). Coming back to it re-checks what's unread.
    final isTop = ModalRoute.of(context)?.isCurrent ?? true;
    if (isTop && !_entry.isTop) _markedUpTo = null;
    _entry.isTop = isTop;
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
    final loaded = _page ?? ChatMessages.empty;
    // Disappeared messages go now; the server's delete can run a day late.
    final now = DateTime.now();
    final messages = loaded.items.where((m) => !m.isExpiredAt(now)).toList();
    _scheduleExpiry(messages, now);
    final page = ChatMessages(
      messages,
      fromCache: loaded.fromCache,
      hasMore: loaded.hasMore,
      loadingMore: loaded.loadingMore,
    );
    final hasMore = page.hasMore;
    // Before marking read: the divider needs the read state as it was.
    _fixUnread(chat, page);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_unreadFixed) _markReadIfNeeded(chat, messages);
      _afterBuild(page);
    });
    final rows = _rows(chat, messages).reversed.toList();
    final nameOf = chatNameLookup(ref, me);
    final since = _awaySince;
    final newBelow = !_away || since == null
        ? 0
        : messages
              .where(
                (m) =>
                    !m.isMine(me) &&
                    !m.isSystem &&
                    !m.hiddenFor.contains(me) &&
                    m.time.isAfter(since),
              )
              .length;

    return Column(
      children: [
        Expanded(
          child: Stack(
            children: [
              _page == null
                  ? const Center(child: CircularProgressIndicator())
                  : NotificationListener<ScrollNotification>(
                      onNotification: (n) {
                        if (hasMore &&
                            !page.loadingMore &&
                            n.metrics.pixels >=
                                n.metrics.maxScrollExtent - 400) {
                          _pager.loadMore();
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
                            _UnreadRow(:final count) => _UnreadDivider(
                              key: _unreadKey,
                              count: count,
                            ),
                            _MessageRow() => _buildMessage(chat, row, nameOf),
                          };
                        },
                      ),
                    ),
              Positioned(
                right: 14,
                bottom: 14,
                child: _ScrollDownButton(
                  visible: _away,
                  count: newBelow,
                  onTap: () {
                    _dropUnreadDivider();
                    _scrollToBottom();
                  },
                ),
              ),
            ],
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
    final theme = Theme.of(context);
    return AnimatedContainer(
      key: key,
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOut,
      margin: EdgeInsets.only(top: row.first ? 6 : 0),
      padding: const EdgeInsets.symmetric(vertical: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: _highlightId == m.id
            ? (isGlass(theme)
                      ? const Color(0xFF0A84FF)
                      : theme.colorScheme.primary)
                  .withValues(alpha: 0.18)
            : Colors.transparent,
      ),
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
                  : () => _goToMessage(m.replyTo!.messageId),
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

/// "12 New Messages": a band across the chat, as in WhatsApp.
class _UnreadDivider extends StatelessWidget {
  final int count;
  const _UnreadDivider({super.key, required this.count});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final glass = isGlass(theme);
    final accent = glass ? const Color(0xFF64D2FF) : theme.colorScheme.primary;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 12),
      padding: const EdgeInsets.symmetric(vertical: 7),
      decoration: BoxDecoration(
        color: glass
            ? Colors.white.withValues(alpha: 0.07)
            : theme.colorScheme.onSurface.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            count == 1 ? '1 New Message' : '$count New Messages',
            style: TextStyle(
              color: accent,
              fontSize: 12,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.3,
            ),
          ),
        ),
      ),
    );
  }
}

/// Round "↓" button with a count of messages that came in below.
class _ScrollDownButton extends StatelessWidget {
  final bool visible;
  final int count;
  final VoidCallback onTap;

  const _ScrollDownButton({
    required this.visible,
    required this.count,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final glass = isGlass(theme);
    final accent = glass ? const Color(0xFF0A84FF) : theme.colorScheme.primary;
    return AnimatedScale(
      scale: visible ? 1 : 0,
      duration: const Duration(milliseconds: 200),
      curve: visible ? Curves.easeOutBack : Curves.easeIn,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          GlassBlur(
            borderRadius: BorderRadius.circular(22),
            child: Material(
              color: glass ? Colors.transparent : theme.colorScheme.surface,
              elevation: glass ? 0 : 3,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onTap,
                child: const SizedBox(
                  width: 44,
                  height: 44,
                  child: Icon(Icons.keyboard_double_arrow_down_rounded),
                ),
              ),
            ),
          ),
          if (count > 0)
            Positioned(
              top: -6,
              right: -4,
              child: Container(
                constraints: const BoxConstraints(minWidth: 20),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  count > 99 ? '99+' : '$count',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: glass ? Colors.white : theme.colorScheme.onPrimary,
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
