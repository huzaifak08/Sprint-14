import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:digital_munshi/models/call_model.dart';
import 'package:digital_munshi/views/call_views/call_actions.dart';
import 'package:digital_munshi/views/call_views/call_permissions.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/helpers/app_platform.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/providers/business_provider/business_provider.dart';
import 'package:digital_munshi/providers/chat_provider/chat_provider.dart';
import 'package:digital_munshi/services/chat_file_service.dart';
import 'package:digital_munshi/services/chat_media.dart';
import 'package:digital_munshi/services/chat_notifications.dart';
import 'package:digital_munshi/services/chat_photo_service.dart';
import 'package:digital_munshi/services/chat_service.dart';
import 'package:digital_munshi/services/chat_sync.dart';
import 'package:digital_munshi/services/chat_video_service.dart';
import 'package:digital_munshi/services/chat_voice_service.dart';
import 'package:digital_munshi/views/chat_views/components/chat_common.dart';
import 'package:digital_munshi/views/chat_views/components/chat_composer.dart';
import 'package:digital_munshi/views/chat_views/components/chat_file_widgets.dart';
import 'package:digital_munshi/views/chat_views/components/chat_photo_widgets.dart';
import 'package:digital_munshi/views/chat_views/components/chat_sheets.dart';
import 'package:digital_munshi/views/chat_views/components/chat_video_widgets.dart';
import 'package:digital_munshi/views/chat_views/components/chat_voice_widgets.dart';
import 'package:digital_munshi/views/chat_views/components/call_entry.dart';
import 'package:digital_munshi/views/chat_views/components/message_widgets.dart';
import 'package:digital_munshi/views/chat_views/photo_send_view.dart';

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

/// My photo still uploading (newest, at the bottom).
class _PendingRow extends _Row {
  final PendingPhoto photo;
  _PendingRow(this.photo);
}

/// My voice message still uploading (newest, at the bottom).
class _PendingVoiceRow extends _Row {
  final PendingVoice voice;
  _PendingVoiceRow(this.voice);
}

/// My video still compressing or uploading (newest, at the bottom).
class _PendingVideoRow extends _Row {
  final PendingVideo video;
  _PendingVideoRow(this.video);
}

/// My document still uploading (newest, at the bottom).
class _PendingFileRow extends _Row {
  final PendingFile file;
  _PendingFileRow(this.file);
}

/// Four or more photos sent together, as one grid; mine may still be
/// uploading.
class _AlbumRow extends _Row {
  final List<_Entry> photos;
  _AlbumRow(this.photos);

  /// The row is found (and flashed) by its first photo's id.
  String get id => photos.first.id;
  List<ChatMessage> get sent => [
    for (final p in photos)
      if (p.message != null) p.message!,
  ];
}

/// A message, or my photo still uploading, in the order they're shown.
class _Entry {
  final ChatMessage? message;
  final PendingPhoto? pending;
  _Entry.message(ChatMessage this.message) : pending = null;
  _Entry.pending(PendingPhoto this.pending) : message = null;

  String get id => message?.id ?? pending!.id;
  DateTime get time => message?.time ?? pending!.sentAt;
}

class _MessageRow extends _Row {
  final ChatMessage message;
  final bool first;
  final bool last;
  _MessageRow(this.message, {required this.first, required this.last});
}

class _ChatViewState extends ConsumerState<ChatView>
    with WidgetsBindingObserver {
  static const _pageSize = 40;

  /// Loads the messages from this phone's history a page at a time; [_page]
  /// is what's loaded (null until the first answer).
  late final ChatSync _sync;
  late final ChatHistoryPager _pager;
  StreamSubscription<ChatMessages>? _pagerSub;
  ChatMessages? _page;

  /// This screen in [ChatPresence]; [_ChatViewState.build] keeps its
  /// "on top" flag current.
  late final ChatScreenEntry _entry;

  /// My photos of this chat still uploading.
  late final ValueListenable<List<PendingPhoto>> _uploads;

  /// My voice messages of this chat still uploading.
  late final ValueListenable<List<PendingVoice>> _voices;

  /// My videos of this chat still on their way.
  late final ValueListenable<List<PendingVideo>> _videos;

  /// My documents of this chat still uploading.
  late final ValueListenable<List<PendingFile>> _files;

  /// Redraws when the next loaded message disappears.
  Timer? _expiryTimer;
  DateTime? _nextExpiry;

  final _scroll = ScrollController();
  final _composer = ChatComposerController();
  final Map<String, GlobalKey> _keys = {};

  /// A photo shown inside an album → the album row's id (to jump to it).
  final Map<String, String> _albumOf = {};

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

  /// The chat has shown on this screen: if it goes from the list now, it
  /// was removed (the two no longer share a business).
  bool _chatSeen = false;

  /// A chat that isn't in the list yet (just created, or the list hasn't
  /// caught up) is looked up once before saying it's gone.
  bool _askedExists = false;
  bool? _chatExists;

  Future<void> _checkExists() async {
    bool exists;
    try {
      exists = await _service.chatExists(widget.chatId);
    } catch (_) {
      exists = false;
    }
    if (mounted) setState(() => _chatExists = exists);
  }

  // Kept from initState: "stopped typing" is also sent from dispose, where
  // `ref` can no longer be used.
  late final ChatService _service;
  late final String _uid;

  @override
  void initState() {
    super.initState();
    _entry = ChatPresence.enter(widget.chatId);
    // Its messages are on screen now: their notification goes.
    ChatNotifications.clear(widget.chatId);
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
    if (!isPhoneApp) _composer.focus.requestFocus();
    _uploads = ChatPhotoSender.instance.pendingFor(widget.chatId);
    _uploads.addListener(_onUploads);
    _voices = ChatVoiceSender.instance.pendingFor(widget.chatId);
    _voices.addListener(_onUploads);
    _videos = ChatVideoSender.instance.pendingFor(widget.chatId);
    _videos.addListener(_onUploads);
    _files = ChatFileSender.instance.pendingFor(widget.chatId);
    _files.addListener(_onUploads);
    _sync = ref.read(chatSyncProvider)!;
    _sync.watch(widget.chatId);
    _pager = _sync.pager(widget.chatId, pageSize: _pageSize);
    _page = _pager.current;
    _pagerSub = _pager.stream.listen((page) {
      if (mounted) setState(() => _page = page);
    });
  }

  void _onUploads() {
    if (mounted) setState(() {});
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
    _sync.unwatch(widget.chatId);
    _uploads.removeListener(_onUploads);
    _voices.removeListener(_onUploads);
    _videos.removeListener(_onUploads);
    _files.removeListener(_onUploads);
    ChatVoicePlayer.instance.stop(chatId: widget.chatId);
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

  List<_Row> _rows(ChatThread chat, List<ChatMessage> messages) {
    final me = _me;

    // Messages, then my photos on their way (until their messages show).
    final shown = {for (final m in messages) m.id};
    final entries = [
      for (final m in messages) _Entry.message(m),
      for (final p in _uploads.value)
        if (!shown.contains(p.id)) _Entry.pending(p),
    ];

    // Photos sent together, with no caption or quote, group into albums.
    String? albumOf(_Entry e) {
      final m = e.message;
      if (m != null) {
        final plain =
            m.type == ChatMessageType.image &&
            m.image != null &&
            !m.isDeleted &&
            m.text.trim().isEmpty &&
            m.replyTo == null;
        return plain && m.album != null ? '${m.senderId}|${m.album}' : null;
      }
      final p = e.pending!;
      final plain = p.caption.isEmpty && p.replyTo == null;
      return plain && p.album != null ? '$me|${p.album}' : null;
    }

    _albumOf.clear();
    final rows = <_Row>[];
    DateTime? day;
    void dayOf(DateTime t) {
      final d = DateUtils.dateOnly(t);
      if (day == null || d != day) {
        rows.add(_DayRow(d));
        day = d;
      }
    }

    var i = 0;
    while (i < entries.length) {
      final e = entries[i];
      final album = albumOf(e);
      var end = i + 1;
      if (album != null) {
        while (end < entries.length && albumOf(entries[end]) == album) {
          end++;
        }
      }
      dayOf(e.time);
      if (album != null && end - i >= chatAlbumMin) {
        final photos = entries.sublist(i, end);
        if (photos.any((p) => p.id == _unreadAnchorId)) {
          rows.add(_UnreadRow(_unreadCount));
        }
        final row = _AlbumRow(photos);
        for (final p in photos.skip(1)) {
          _albumOf[p.id] = row.id;
        }
        rows.add(row);
        i = end;
        continue;
      }
      final m = e.message;
      if (m == null) {
        rows.add(_PendingRow(e.pending!));
        i++;
        continue;
      }
      bool sameRun(_Entry? other) {
        final o = other?.message;
        return o != null &&
            !o.isSystem &&
            !m.isSystem &&
            !o.isCall &&
            !m.isCall &&
            o.senderId == m.senderId &&
            DateUtils.isSameDay(o.time, m.time) &&
            (o.time.difference(m.time).inMinutes).abs() < 5;
      }

      final prev = i > 0 ? entries[i - 1] : null;
      final next = i < entries.length - 1 ? entries[i + 1] : null;
      if (m.id == _unreadAnchorId) rows.add(_UnreadRow(_unreadCount));
      rows.add(_MessageRow(m, first: !sameRun(prev), last: !sameRun(next)));
      i++;
    }
    // Still on their way, in the order they were sent.
    final outgoing = <({DateTime at, _Row row})>[
      for (final v in _voices.value)
        if (!shown.contains(v.id)) (at: v.sentAt, row: _PendingVoiceRow(v)),
      for (final v in _videos.value)
        if (!shown.contains(v.id)) (at: v.sentAt, row: _PendingVideoRow(v)),
      for (final f in _files.value)
        if (!shown.contains(f.id)) (at: f.sentAt, row: _PendingFileRow(f)),
    ]..sort((a, b) => a.at.compareTo(b.at));
    for (final o in outgoing) {
      dayOf(o.at);
      rows.add(o.row);
    }
    return rows;
  }

  /// Redraws when the next of [messages] disappears, so it goes on time
  /// even if nothing else changes.
  void _scheduleExpiry(List<ChatMessage> messages, DateTime now) {
    DateTime? next;
    for (final m in messages) {
      final e = m.disappearsAt;
      if (e == null) continue;
      if (next == null || e.isBefore(next)) next = e;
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
    // Call entries count as unread only when missed (as on the server).
    final visible = page.items
        .where(
          (m) =>
              !m.isSystem && (!m.isCall || (m.call?.missedForCallee ?? false)),
        )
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
      if (page.items.any((m) => m.id == focus) || _albumOf.containsKey(focus)) {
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
  Future<void> _goToMessage(String id) async {
    // A photo inside an album: go to (and flash) the album.
    final messageId = _albumOf[id] ?? id;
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
      canReply: !m.isDeleted && chat.isOpen && !m.isCall,
      canCopy: !m.isDeleted && m.text.isNotEmpty && !m.isCall,
      canEdit: chat.isOpen && !m.isCall && m.canEdit(me, now),
      editMinutesLeft:
          chatEditWindow.inMinutes - now.difference(m.time).inMinutes,
      canDeleteForEveryone: !chat.archived && m.canDeleteForEveryone(me, now),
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
        // Its photo, voice note, video or document leaves the phone with it.
        if (m.voice != null) ChatVoicePlayer.instance.stop(chatId: chat.id);
        // Refused by the server: it never left this phone.
        final delete = m.status == ChatSendStatus.failed
            ? service.forgetFailed(chat.id, m.id)
            : service.deleteForMe(chat.id, [m.id]);
        delete.catchError((_) => AppToast.error("Couldn't delete it."));
      case MessageAction.deleteForEveryone:
        final ok = await confirmDeleteForEveryone(context);
        if (ok != true) return;
        service
            .deleteForEveryone(chat.id, m.id)
            .catchError((_) => AppToast.error("Couldn't delete it."));
    }
  }

  /// Empties the chat on this phone (the other person keeps theirs).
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
      AppToast.error("Couldn't clear the chat.");
    }
  }

  /// An archived chat: removes it and its history from this phone.
  Future<void> _deleteFromPhone(ChatThread chat) async {
    final ok = await confirmDeleteArchivedChat(context);
    if (ok != true || !mounted) return;
    try {
      await ref.read(chatServiceProvider).deleteFromPhone(chat.id);
      if (mounted) Navigator.of(context).maybePop();
    } catch (_) {
      AppToast.error("Couldn't delete the chat.");
    }
  }

  /// The "+" button: a photo from the camera or gallery, or a product.
  Future<void> _attach(ChatThread chat) async {
    final choice = await showAttachSheet(context);
    if (!mounted || choice == null) return;
    switch (choice) {
      case ChatAttachment.camera:
        final capture = await showCameraSheet(context);
        if (!mounted || capture == null) return;
        switch (capture) {
          case CameraCapture.photo:
            await _pickPhotos(chat, camera: true);
          case CameraCapture.video:
            await _pickVideo(chat, camera: true);
        }
      case ChatAttachment.photos:
        await _pickPhotos(chat, camera: false);
      case ChatAttachment.video:
        await _pickVideo(chat, camera: false);
      case ChatAttachment.document:
        await _pickDocuments(chat);
      case ChatAttachment.product:
        await _pickProduct(chat);
    }
  }

  /// Picks photos (up to 10), shows them for captions, then sends each as
  /// its own message. They upload in the background, shrunk on the phone
  /// first (see [preparePhoto]).
  Future<void> _pickPhotos(ChatThread chat, {required bool camera}) async {
    final picker = ImagePicker();
    List<XFile> files;
    try {
      if (camera) {
        final shot = await picker.pickImage(
          source: ImageSource.camera,
          requestFullMetadata: false,
        );
        files = [?shot];
      } else {
        files = await picker.pickMultiImage(
          limit: 10,
          requestFullMetadata: false,
        );
      }
    } catch (_) {
      AppToast.error("Couldn't open ${camera ? 'the camera' : 'your photos'}.");
      return;
    }
    if (files.isEmpty || !mounted) return;
    final picked = await showPhotoSendView(
      context,
      paths: files.take(10).map((f) => f.path).toList(),
      toName: chatNameOf(ref, widget.otherId),
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    final replyTo = _composer.replyTo;
    if (replyTo != null) _composer.cancel();
    ChatPhotoSender.instance.send(
      service: _service,
      chat: chat,
      me: _me,
      photos: picked,
      replyTo: replyTo,
      onError: AppToast.error,
    );
    _dropUnreadDivider();
    _scrollToBottom();
  }

  void _sendVoice(ChatThread chat, VoiceRecording recording) {
    final replyTo = _composer.replyTo;
    if (replyTo != null) _composer.cancel();
    ChatVoiceSender.instance.send(
      service: _service,
      chat: chat,
      me: _me,
      recording: recording,
      replyTo: replyTo,
      onError: AppToast.error,
    );
    _dropUnreadDivider();
    _scrollToBottom();
  }

  /// Records a video with the camera, or picks one from the gallery (up to
  /// [ChatVideoLimits.maxDuration]), shows it for a caption, then shrinks
  /// and uploads it in the background.
  Future<void> _pickVideo(ChatThread chat, {required bool camera}) async {
    XFile? file;
    try {
      file = await ImagePicker().pickVideo(
        source: camera ? ImageSource.camera : ImageSource.gallery,
        preferredCameraDevice: CameraDevice.rear,
        // The camera stops recording here by itself.
        maxDuration: ChatVideoLimits.maxDuration,
      );
    } catch (_) {
      AppToast.error("Couldn't open ${camera ? 'the camera' : 'your videos'}.");
      return;
    }
    if (file == null || !mounted) return;
    final pick = await inspectVideo(file.path);
    if (!mounted) {
      deleteTempCopy(file.path);
      return;
    }
    if (pick == null) {
      deleteTempCopy(file.path);
      AppToast.error("That video couldn't be read.");
      return;
    }
    // A little slack: lengths are rounded differently by each phone.
    if (pick.duration >
        ChatVideoLimits.maxDuration + const Duration(seconds: 1)) {
      deleteTempCopy(file.path);
      AppToast.error(
        'Videos can be up to ${ChatVideoLimits.maxDuration.inMinutes} '
        'minutes long.',
      );
      return;
    }
    final caption = await showVideoSendSheet(
      context,
      pick: pick,
      toName: chatNameOf(ref, widget.otherId),
    );
    if (caption == null || !mounted) {
      deleteTempCopy(file.path);
      return;
    }
    final replyTo = _composer.replyTo;
    if (replyTo != null) _composer.cancel();
    ChatVideoSender.instance.send(
      service: _service,
      chat: chat,
      me: _me,
      pick: pick,
      caption: caption,
      replyTo: replyTo,
      onError: AppToast.error,
    );
    _dropUnreadDivider();
    _scrollToBottom();
  }

  /// Picks documents (PDF, Word, Excel...; up to 10, each at most
  /// [ChatFile.maxBytes]), asks, then uploads each as its own message.
  Future<void> _pickDocuments(ChatThread chat) async {
    List<PlatformFile> files;
    try {
      files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ChatFile.extensions,
      );
    } catch (_) {
      AppToast.error("Couldn't open your files.");
      return;
    }
    if (files.isEmpty || !mounted) return;
    final picks = <DocumentPick>[];
    var skipped = 0;
    for (final f in files.take(10)) {
      final path = f.path;
      final size = f.lengthSync() ?? await f.length() ?? 0;
      if (path == null ||
          size <= 0 ||
          size > ChatFile.maxBytes ||
          !ChatFile.allowed(f.name)) {
        skipped++;
        if (path != null) deleteTempCopy(path);
        continue;
      }
      picks.add((path: path, name: f.name, size: size));
    }
    if (!mounted) return;
    if (skipped > 0) {
      AppToast.error(
        skipped == 1
            ? 'One file was skipped: documents can be up to '
                  '${ChatFile.maxBytes ~/ (1024 * 1024)} MB.'
            : '$skipped files were skipped: documents can be up to '
                  '${ChatFile.maxBytes ~/ (1024 * 1024)} MB.',
      );
    }
    if (picks.isEmpty) return;
    final ok = await confirmSendDocuments(
      context,
      picks: picks,
      toName: chatNameOf(ref, widget.otherId),
    );
    if (ok != true || !mounted) {
      for (final p in picks) {
        deleteTempCopy(p.path);
      }
      return;
    }
    final replyTo = _composer.replyTo;
    if (replyTo != null) _composer.cancel();
    ChatFileSender.instance.send(
      service: _service,
      chat: chat,
      me: _me,
      picks: picks,
      replyTo: replyTo,
      onError: AppToast.error,
    );
    _dropUnreadDivider();
    _scrollToBottom();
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
    if (chat != null) {
      _chatSeen = true;
    } else if (chatsLoaded && !_chatSeen && !_askedExists) {
      _askedExists = true;
      _checkExists();
    }
    final gone =
        chat == null && chatsLoaded && (_chatSeen || _chatExists == false);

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
        titleSpacing: isPhoneApp ? 0 : 16, // a PC shows no back arrow
        flexibleSpace: glassBarBlur(theme),
        title: Row(
          children: [
            ChatAvatar(
              uid: widget.otherId,
              size: 38,
              showPresence: !(chat?.isBlocked ?? false),
            ),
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
                  if (chat != null && chat.archived)
                    Text(
                      'Archived',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.6,
                        ),
                      ),
                    )
                  else if (chat != null && !chat.isBlocked)
                    _HeaderStatus(
                      otherId: widget.otherId,
                      fallback: [
                        ?businessName,
                        if (chat.retentionDays > 0)
                          retentionLabel(chat.retentionDays),
                      ].join('  •  '),
                    ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          // Voice call: only in a live chat, only on Android for now.
          if (chat != null && chat.isOpen && callsSupported)
            IconButton(
              tooltip: 'Voice call',
              icon: const Icon(Icons.call_rounded),
              onPressed: () => startVoiceCall(
                context,
                ref,
                CallPeer(uid: widget.otherId, name: name),
                chat.id,
              ),
            ),
          if (chat != null && chat.archived)
            IconButton(
              tooltip: 'Delete from $thisDevice',
              icon: Icon(
                Icons.delete_outline_rounded,
                color: theme.colorScheme.error,
              ),
              onPressed: () => _deleteFromPhone(chat),
            )
          else if (chat != null)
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
                } else if (v == 'block') {
                  toggleBlocked(context, ref, chat);
                } else if (v == 'clear') {
                  _clearChat(chat);
                }
              },
              itemBuilder: (_) => [
                if (!chat.isBlocked)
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
                PopupMenuItem(
                  value: 'block',
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.block_rounded),
                    title: Text(chat.isBlockedBy(me) ? 'Unblock' : 'Block'),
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
      body: chat != null
          ? _buildBody(theme, chat)
          : gone
          ? const _ChatGone()
          : const Center(child: CircularProgressIndicator()),
    );
  }

  Widget _buildBody(ThemeData theme, ChatThread chat) {
    final me = _me;
    final loaded = _page ?? ChatMessages.empty;
    // Disappeared messages go now; the server's delete can run a day late.
    final now = DateTime.now();
    final messages = loaded.items.where((m) => !m.isGoneAt(now)).toList();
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
      if (_unreadFixed && !chat.archived) _markReadIfNeeded(chat, messages);
      _afterBuild(page);
    });
    final rows = _rows(chat, messages).reversed.toList();
    final nameOf = chatNameLookup(ref, me);
    final since = _awaySince;
    final newBelow = !_away || since == null
        ? 0
        : messages
              .where(
                (m) => !m.isMine(me) && !m.isSystem && m.time.isAfter(since),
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
                              stamp: chat.isBlocked
                                  ? null
                                  : chat.typing[widget.otherId],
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
                                      text: retentionNote(chat),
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
                            _PendingRow(:final photo) => _buildPending(photo),
                            _PendingVoiceRow(:final voice) =>
                              _buildPendingVoice(voice),
                            _PendingVideoRow(:final video) =>
                              _buildPendingVideo(video),
                            _PendingFileRow(:final file) => _buildPendingFile(
                              file,
                            ),
                            _AlbumRow() => _buildAlbum(chat, row, nameOf),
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
        if (chat.archived)
          const _ClosedBar(
            icon: Icons.archive_outlined,
            text: "Archived: you can't send messages in this chat.",
          )
        else if (chat.isBlockedBy(me))
          _ClosedBar(
            icon: Icons.block_rounded,
            text: 'You blocked this person.',
            action: TextButton(
              onPressed: () => toggleBlocked(context, ref, chat),
              child: const Text('Unblock'),
            ),
          )
        else if (chat.isBlocked)
          const _ClosedBar(
            icon: Icons.block_rounded,
            text: "You can't message this person.",
          )
        else
          ChatComposer(
            controller: _composer,
            nameOf: nameOf,
            onSend: () => _send(chat),
            onAttach: () => _attach(chat),
            onVoice: (recording) => _sendVoice(chat, recording),
            onRecordStart: () {
              ChatVoicePlayer.instance.stop();
              _stopTyping();
            },
          ),
      ],
    );
  }

  /// The note at the top of the chat: how long messages are kept.
  static String retentionNote(ChatThread chat) {
    if (chat.archived) {
      return 'You no longer share a business. This chat is kept on '
          '$thisDevice; new messages can\'t be sent.';
    }
    if (chat.retentionDays <= 0) {
      return 'Messages are kept on your phones. Either of you can turn on '
          'disappearing messages.';
    }
    return 'Messages disappear ${retentionLabel(chat.retentionDays)} after '
        'they are sent. Either of you can change this.';
  }

  Widget _buildMessage(
    ChatThread chat,
    _MessageRow row,
    String Function(String) nameOf,
  ) {
    final m = row.message;
    final me = _me;
    if (m.isSystem) {
      if (m.event == ChatEvent.missed) {
        final n = m.missed ?? 0;
        return SystemNote(
          icon: Icons.history_toggle_off_rounded,
          text:
              '$n ${n == 1 ? 'message' : 'messages'} disappeared before '
              'reaching $thisDevice',
        );
      }
      final who = m.isMine(me) ? 'You' : nameOf(m.senderId);
      return SystemNote(text: retentionEventText(who, m.days ?? 0));
    }
    final mine = m.isMine(me);
    final key = _keys.putIfAbsent(m.id, () => GlobalKey());
    final theme = Theme.of(context);
    if (m.isCall && !m.isDeleted) {
      final name = nameOf(widget.otherId);
      return KeyedSubtree(
        key: key,
        child: CallEntryBubble(
          message: m,
          mine: mine,
          onLongPress: () => _showActions(chat, m),
          onTap: !chat.isOpen || !callsSupported
              ? null
              : () async {
                  if (!await confirmCallBack(context, name)) return;
                  if (!mounted) return;
                  await startVoiceCall(
                    context,
                    ref,
                    CallPeer(uid: widget.otherId, name: name),
                    chat.id,
                  );
                },
        ),
      );
    }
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
        enabled: !m.isDeleted && chat.isOpen,
        onReply: () => _reply(m),
        child: Column(
          crossAxisAlignment: mine
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          children: [
            MessageBubble(
              chatId: chat.id,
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
              onPhotoTap: m.image == null
                  ? null
                  : () => _openPhotos([m], 0, nameOf),
              onVideoTap: m.video == null
                  ? null
                  : () => openChatVideo(
                      context,
                      file: ChatMedia.instance.fileOf(m.id)!,
                      video: m.video!,
                      title: mine ? 'You' : nameOf(m.senderId),
                      subtitle: '${chatDayLabel(m.time)}, ${chatClock(m.time)}',
                      caption: m.text,
                    ),
              onVoicePlayed: mine || m.playedAt != null
                  ? null
                  : () => _service.markPlayed(chat.id, m.id),
              onProductTap: m.product == null
                  ? null
                  : () async {
                      final ask = await showSharedProductSheet(
                        context,
                        m.product!,
                      );
                      if (ask == true && chat.isOpen) _reply(m);
                    },
              tick: mine ? chat.tickOf(m, widget.otherId) : null,
            ),
          ],
        ),
      ),
    );
  }
}

/// In place of the composer when messages can't be sent: why, and what to do.
class _ClosedBar extends StatelessWidget {
  final IconData icon;
  final String text;
  final Widget? action;
  const _ClosedBar({required this.icon, required this.text, this.action});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 18,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                text,
                style: TextStyle(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                ),
              ),
            ),
            if (action != null) ...[const SizedBox(width: 8), action!],
          ],
        ),
      ),
    );
  }
}

/// Builds my photo that's still uploading, and albums.
extension on _ChatViewState {
  /// Opens [photos] full screen at [index], swiping between them.
  void _openPhotos(
    List<ChatMessage> photos,
    int index,
    String Function(String) nameOf,
  ) {
    final first = photos[index];
    openChatPhotos(
      context,
      title: first.isMine(_me) ? 'You' : nameOf(first.senderId),
      initialIndex: index,
      photos: [
        for (final m in photos)
          (
            media: ChatMediaRef.of(widget.chatId, m)!,
            image: m.image!,
            heroTag: MessageBubble.photoHeroTag(m.id),
            subtitle: '${chatDayLabel(m.time)}, ${chatClock(m.time)}',
          ),
      ],
    );
  }

  /// Replies to a whole album: quotes its first photo as "N photos".
  void _replyToAlbum(List<ChatMessage> sent) {
    if (sent.isEmpty) return;
    final first = sent.first;
    _composer.startReply(
      ReplyRef(
        messageId: first.id,
        senderId: first.senderId,
        type: ChatMessageType.image,
        text: '${sent.length} photos',
        thumb: first.image?.thumb ?? '',
        url: first.image?.url ?? '',
      ),
    );
  }

  Future<void> _albumActions(ChatThread chat, List<ChatMessage> sent) async {
    if (sent.isEmpty) return;
    final me = _me;
    final action = await showMessageActions(
      context,
      message: sent.first,
      preview: '${sent.length} photos',
      canReply: chat.isOpen,
      canCopy: false,
      canEdit: false,
      editMinutesLeft: 0,
      canDeleteForEveryone:
          !chat.archived &&
          sent.every((m) => m.canDeleteForEveryone(me, DateTime.now())),
    );
    if (!mounted || action == null) return;
    final service = ref.read(chatServiceProvider);
    switch (action) {
      case MessageAction.reply:
        _replyToAlbum(sent);
      case MessageAction.copy || MessageAction.edit:
        break;
      case MessageAction.deleteForMe:
        service
            .deleteForMe(chat.id, [for (final m in sent) m.id])
            .catchError((_) => AppToast.error("Couldn't delete it."));
      case MessageAction.deleteForEveryone:
        final ok = await confirmDeleteForEveryone(context);
        if (ok != true) return;
        for (final m in sent) {
          service
              .deleteForEveryone(chat.id, m.id)
              .catchError((_) => AppToast.error("Couldn't delete it."));
        }
    }
  }

  Widget _buildAlbum(
    ChatThread chat,
    _AlbumRow row,
    String Function(String) nameOf,
  ) {
    final theme = Theme.of(context);
    final colors = ChatColors.of(theme);
    final sent = row.sent;
    final first = row.photos.first;
    final mine = first.pending != null || first.message!.isMine(_me);
    // The album's ticks: those of its least far along photo.
    final tick = row.photos
        .map(
          (p) => p.message == null
              ? ChatTick.pending
              : chat.tickOf(p.message!, widget.otherId),
        )
        .reduce((a, b) => a.index <= b.index ? a : b);
    final meta = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          chatClock(row.photos.last.time),
          style: const TextStyle(
            fontSize: 10.5,
            color: Colors.white,
            fontWeight: FontWeight.w500,
          ),
        ),
        if (mine) ...[
          const SizedBox(width: 3),
          MessageTicks(
            tick: tick,
            color: Colors.white,
            readColor: ChatColors.readOnPhoto,
          ),
        ],
      ],
    );
    final key = _keys.putIfAbsent(row.id, () => GlobalKey());
    final highlighted = _highlightId == row.id;
    return AnimatedContainer(
      key: key,
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOut,
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(vertical: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: highlighted
            ? (isGlass(theme)
                      ? const Color(0xFF0A84FF)
                      : theme.colorScheme.primary)
                  .withValues(alpha: 0.18)
            : Colors.transparent,
      ),
      child: SwipeToReply(
        enabled: sent.isNotEmpty && chat.isOpen,
        onReply: () => _replyToAlbum(sent),
        child: Column(
          crossAxisAlignment: mine
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          children: [
            PhotoAlbumBubble(
              tiles: [
                for (final p in row.photos)
                  p.pending != null
                      ? AlbumTile.uploading(p.pending!)
                      : AlbumTile.sent(
                          p.message!.image!,
                          ChatMediaRef.of(chat.id, p.message!)!,
                          MessageBubble.photoHeroTag(p.id),
                        ),
              ],
              mine: mine,
              color: mine ? colors.mine : colors.theirs,
              gradient: mine ? colors.mineGradient : null,
              border: mine ? null : colors.theirsBorder,
              highlighted: highlighted,
              meta: meta,
              onTap: (i) {
                final m = row.photos[i].message;
                if (m == null) return;
                _openPhotos(sent, sent.indexOf(m), nameOf);
              },
              onRetry: (p) => ChatPhotoSender.instance.retry(
                _service,
                p,
                onError: AppToast.error,
              ),
              onLongPress: () {
                HapticFeedback.mediumImpact();
                _albumActions(chat, sent);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPendingFile(PendingFile file) {
    final colors = ChatColors.of(Theme.of(context));
    return PendingFileBubble(
      file: file,
      bubbleColor: colors.mine,
      bubbleGradient: colors.mineGradient,
      textColor: colors.onMine,
      onRetry: () => ChatFileSender.instance.retry(
        _service,
        file,
        onError: AppToast.error,
      ),
      onDiscard: () => ChatFileSender.instance.discard(file),
    );
  }

  Widget _buildPendingVideo(PendingVideo video) {
    final colors = ChatColors.of(Theme.of(context));
    return PendingVideoBubble(
      video: video,
      bubbleColor: colors.mine,
      bubbleGradient: colors.mineGradient,
      textColor: colors.onMine,
      onRetry: () => ChatVideoSender.instance.retry(
        _service,
        video,
        onError: AppToast.error,
      ),
      onDiscard: () => ChatVideoSender.instance.discard(video),
    );
  }

  Widget _buildPendingVoice(PendingVoice voice) {
    final colors = ChatColors.of(Theme.of(context));
    return PendingVoiceBubble(
      voice: voice,
      bubbleColor: colors.mine,
      bubbleGradient: colors.mineGradient,
      textColor: colors.onMine,
      onRetry: () => ChatVoiceSender.instance.retry(
        _service,
        voice,
        onError: AppToast.error,
      ),
      onDiscard: () => ChatVoiceSender.instance.discard(voice),
    );
  }

  Widget _buildPending(PendingPhoto photo) {
    final colors = ChatColors.of(Theme.of(context));
    return PendingPhotoBubble(
      photo: photo,
      bubbleColor: colors.mine,
      bubbleGradient: colors.mineGradient,
      textColor: colors.onMine,
      onRetry: () => ChatPhotoSender.instance.retry(
        _service,
        photo,
        onError: AppToast.error,
      ),
      onDiscard: () => ChatPhotoSender.instance.discard(photo),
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
