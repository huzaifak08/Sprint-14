import 'dart:async';
import 'dart:developer' as dev;
import 'dart:math' as math;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:digital_munshi/cache/chat/chat_store.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/models/chat_model.dart';

/// Keeps this phone's chat history ([ChatStore]) up to date with Firestore,
/// reading each message once.
///
/// One listener on the user's chats tells it what changed: a chat whose
/// changedAt moved past what was last fetched gets the messages changed
/// since (by updatedAt). The chat on screen is also watched live, so its
/// messages arrive without waiting for the server's bookkeeping.
class ChatSync {
  ChatSync({
    required this.me,
    required this.store,
    FirebaseFirestore? db,
    bool Function(String chatId)? isOnScreen,
  }) : _db = db ?? FirebaseFirestore.instance,
       _isOnScreen = isOnScreen ?? ((_) => false);

  final String me;
  final ChatStore store;
  final FirebaseFirestore _db;

  /// The chat is open in front of the user (it's marked read instead of
  /// delivered).
  final bool Function(String chatId) _isOnScreen;

  /// Messages per fetch.
  static const batch = 300;

  /// Nothing disappears sooner than a day after it was sent: a gap found
  /// sooner than this after the last fetch can't be real.
  static const _quiet = Duration(hours: 23);

  CollectionReference<Map<String, dynamic>> get _chats =>
      _db.collection(chatsCollection);

  CollectionReference<Map<String, dynamic>> _messages(String chatId) =>
      _chats.doc(chatId).collection(messagesCollection);

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _chatsSub;
  StreamSubscription<String>? _storeSub;
  bool _closed = false;

  /// The chats as the server has them (without this phone's history).
  final Map<String, ChatThread> _server = {};
  bool _serverLoaded = false;
  bool _lastFromCache = true;

  /// Chats this phone keeps, by id (archived ones only exist here).
  final Map<String, StoredChat> _stored = {};

  /// The latest message shown in each chat, from the history.
  final Map<String, ChatPreview?> _latest = {};

  /// Merged chats as last sent out (kept, so unchanged chats stay the same
  /// object and screens watching one chat aren't rebuilt by another).
  final Map<String, ChatThread> _out = {};
  final _threads = StreamController<List<ChatThread>>.broadcast();
  List<ChatThread>? _current;

  /// Chat snapshots are handled one after another.
  Future<void> _chain = Future.value();

  /// Chats caught up with the server since this started.
  final Set<String> _caughtUp = {};

  final Map<String, Future<void>> _running = {};
  final Set<String> _again = {};
  final Map<String, StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>
  _live = {};
  final Map<String, int> _watchers = {};

  /// Every chat, newest activity first: the server's chats with this
  /// phone's latest message, then the archived ones.
  Stream<List<ChatThread>> get threads async* {
    final now = _current;
    if (now != null) yield now;
    yield* _threads.stream;
  }

  List<ChatThread>? get current => _current;

  /// [chatId] has been brought up to date with the server since the app
  /// started (until then its history may be missing the newest messages).
  bool isCaughtUp(String chatId) => _caughtUp.contains(chatId);

  /// Starts listening. Safe offline: the history shows meanwhile.
  Future<void> start() async {
    _storeSub = store.changes.listen(_onStoreChange);
    try {
      await store.purgeGone(DateTime.now());
      for (final c in await store.chats()) {
        final latest = await _latestOf(c.id);
        // A change read since is newer than this.
        if (_reads.containsKey(c.id)) continue;
        _stored[c.id] = c;
        _latest[c.id] = latest;
      }
    } catch (e) {
      dev.log('Chat history not loaded: $e', name: 'ChatSync');
    }
    if (_closed) return;
    _emit();
    _chatsSub = _chats
        .where('members', arrayContains: me)
        .snapshots(includeMetadataChanges: true)
        .listen(
          (snap) {
            _chain = _chain
                .then((_) => _onChats(snap))
                .catchError(
                  (Object e) =>
                      dev.log('Chats not saved: $e', name: 'ChatSync'),
                );
          },
          onError: (Object e) {
            dev.log('Chats failed: $e', name: 'ChatSync');
            _serverLoaded = true;
            _emit();
          },
        );
  }

  Future<ChatPreview?> _latestOf(String chatId) async {
    final m = await store.latest(chatId, DateTime.now());
    return m == null ? null : ChatPreview.of(m);
  }

  /// The server's summary of each chat's latest message, when it's newer
  /// than anything this phone has (it hasn't arrived here yet): shown
  /// until it does. Null when the phone's own is the one to show.
  final Map<String, ChatPreview?> _serverLatest = {};

  /// Reads of each chat after a change, numbered: a slow read finishing
  /// after a newer one is dropped, so it can't put an older message back.
  final Map<String, int> _reads = {};

  Future<void> _onStoreChange(String chatId) async {
    if (_closed) return;
    final read = (_reads[chatId] ?? 0) + 1;
    _reads[chatId] = read;
    try {
      final latest = await _latestOf(chatId);
      final stored = await store.chat(chatId);
      final serverLatest = await _serverLatestOf(chatId, stored);
      if (_closed || _reads[chatId] != read) return;
      _latest[chatId] = latest;
      _serverLatest[chatId] = serverLatest;
      if (stored == null) {
        _stored.remove(chatId);
      } else {
        _stored[chatId] = stored;
      }
      _emit();
    } catch (e) {
      dev.log('Chat history read failed: $e', name: 'ChatSync');
    }
  }

  /// The server's latest message of [chatId], if this phone doesn't have
  /// it: not fetched yet. Left out when it's here (shown or deleted for
  /// me), from before the chat was cleared here, or already disappeared.
  Future<ChatPreview?> _serverLatestOf(
    String chatId,
    StoredChat? stored,
  ) async {
    final server = _server[chatId];
    final p = server?.lastMessage;
    if (server == null || p == null || p.id.isEmpty) return null;
    final at = p.at ?? server.lastMessageAt;
    if (at == null) return null;
    final gone = p.expireAt;
    if (gone != null && !gone.isAfter(DateTime.now())) return null;
    if (stored != null && at.millisecondsSinceEpoch <= stored.clearedAt) {
      return null;
    }
    if (await store.hasMessage(p.id)) return null;
    return p.at != null
        ? p
        : ChatPreview(
            id: p.id,
            type: p.type,
            text: p.text,
            senderId: p.senderId,
            deleted: p.deleted,
            event: p.event,
            days: p.days,
            at: at,
            expireAt: p.expireAt,
          );
  }

  Future<void> _onChats(QuerySnapshot<Map<String, dynamic>> snap) async {
    if (_closed) return;
    final fromCache = snap.metadata.isFromCache;
    final cameOnline = _lastFromCache && !fromCache;
    _lastFromCache = fromCache;
    for (final change in snap.docChanges) {
      final id = change.doc.id;
      if (change.type == DocumentChangeType.removed) {
        _server.remove(id);
        continue;
      }
      final data = change.doc.data() ?? const <String, dynamic>{};
      _server[id] = ChatThread.fromMap(id, data);
      try {
        await store.saveChat(id, data);
      } catch (e) {
        dev.log('Chat not saved: $e', name: 'ChatSync');
      }
    }
    if (_closed) return;
    if (!fromCache) {
      // Closed by the server (no shared business any more): keep it here.
      final closed = _stored.keys
          .where((id) => !_server.containsKey(id) && !_stored[id]!.archived)
          .toList();
      if (closed.isNotEmpty) await store.archive(closed);
    }
    _serverLoaded = true;
    _emit();
    for (final change in snap.docChanges) {
      if (change.type != DocumentChangeType.removed) {
        unawaited(catchUp(change.doc.id));
      }
    }
    // Offline until now: what came from the cache may be behind.
    if (cameOnline) {
      for (final id in _server.keys) {
        unawaited(catchUp(id));
      }
    }
  }

  /// Sends out the chats: the server's, with this phone's latest message;
  /// archived ones from the history; before the server answers (offline),
  /// every chat the history has.
  void _emit() {
    // Nothing kept here yet: wait for the server (no empty flash).
    if (_closed || (!_serverLoaded && _stored.isEmpty)) return;
    final next = <ChatThread>[];
    for (final id in {..._server.keys, ..._stored.keys}) {
      final server = _server[id];
      final stored = _stored[id];
      ChatThread base;
      if (server != null) {
        base = server;
      } else if (stored != null && (stored.archived || !_serverLoaded)) {
        base = stored.thread;
      } else {
        continue; // gone from the server, being archived
      }
      // This phone's latest, unless the server has a newer message that
      // hasn't arrived yet (the list then shows what the push said).
      var latest = _latest[id];
      final ahead = server == null ? null : _serverLatest[id];
      if (ahead != null &&
          (latest == null ||
              latest.at == null ||
              ahead.at!.isAfter(latest.at!))) {
        latest = ahead;
      }
      // Not fetched yet (new phone): the server's summary meanwhile.
      final waiting = server != null && stored?.synced != true;
      final merged = latest != null
          ? base.copyWith(lastMessage: latest, lastMessageAt: latest.at)
          : waiting
          ? base
          : base.copyWith(clearLast: true);
      final old = _out[id];
      final same =
          old != null &&
          identical(_source[id], server) &&
          old.archived == merged.archived &&
          old.lastMessage == merged.lastMessage;
      next.add(same ? old : merged);
      _source[id] = server;
    }
    _out
      ..clear()
      ..addEntries(next.map((c) => MapEntry(c.id, c)));
    _source.removeWhere((id, _) => !_out.containsKey(id));
    next.sort((a, b) {
      if (a.archived != b.archived) return a.archived ? 1 : -1;
      return b.activityAt.compareTo(a.activityAt);
    });
    _current = next;
    _threads.add(next);
  }

  /// The server's copy each sent-out chat was made from.
  final Map<String, ChatThread?> _source = {};

  // ----------------------------------------------------------- fetching

  /// Fetches [chatId]'s messages changed since the last fetch (all of
  /// them, the first time). One at a time per chat; asked again while
  /// running, it runs once more after.
  Future<void> catchUp(String chatId) {
    final running = _running[chatId];
    if (running != null) {
      _again.add(chatId);
      return running;
    }
    final f = _catchUp(chatId)
        .catchError((Object e) {
          // ignore: avoid_print
          print('OK DIAG not fetched: $e');
          dev.log('Chat $chatId not fetched: $e', name: 'ChatSync');
        })
        .whenComplete(() {
          _running.remove(chatId);
          if (_again.remove(chatId) && !_closed) catchUp(chatId);
        });
    _running[chatId] = f;
    return f;
  }

  Future<void> _catchUp(String chatId) async {
    final thread = _server[chatId];
    if (thread == null || _closed) return;
    // ignore: avoid_print
    print('OK DIAG sync start closed=$_closed');
    final st = await store.chat(chatId);
    if (st == null) return;
    await _confirmMine(chatId);
    final changed = chatMillis(thread.changedAt);
    // ignore: avoid_print
    print('OK DIAG sync changed=$changed cursor=${st.cursor} synced=${st.synced}');
    if (st.synced && (changed == null || changed <= st.cursor)) {
      _markCaughtUp(chatId);
      return;
    }

    var cursor = st.cursor;
    var fresh = 0;
    int? oldestFresh;
    var newestTheirs = 0;
    var complete = true;

    Future<int> take(QuerySnapshot<Map<String, dynamic>> snap) async {
      // ignore: avoid_print
      print('OK DIAG sync got ${snap.docs.map((d) => '${d.id.length > 8 ? d.id.substring(0, 8) : d.id}:${d.metadata.hasPendingWrites}').toList()} cache=${snap.metadata.isFromCache}');
      final docs = [
        for (final d in snap.docs)
          if (!d.metadata.hasPendingWrites) (id: d.id, data: d.data()),
      ];
      for (final d in docs) {
        final updated = chatMillis(d.data['updatedAt']);
        if (updated != null) cursor = math.max(cursor, updated);
        final created = chatMillis(d.data['createdAt']);
        if (created != null && d.data['senderId'] != me) {
          newestTheirs = math.max(newestTheirs, created);
        }
      }
      final n = await store.ingest(chatId, docs);
      if (n > 0) {
        for (final d in docs) {
          final created = chatMillis(d.data['createdAt']);
          if (created != null) {
            oldestFresh = oldestFresh == null
                ? created
                : math.min(oldestFresh!, created);
          }
        }
      }
      fresh += n;
      return snap.docs.length;
    }

    if (!st.synced) {
      DocumentSnapshot<Map<String, dynamic>>? last;
      while (!_closed) {
        var q = _messages(chatId).orderBy('createdAt').limit(batch);
        if (last != null) q = q.startAfterDocument(last);
        final snap = await q.get();
        if (snap.metadata.isFromCache) complete = false;
        if (await take(snap) < batch) break;
        last = snap.docs.last;
      }
    } else {
      var from = st.cursor;
      while (!_closed) {
        final snap = await _messages(chatId)
            .where(
              'updatedAt',
              isGreaterThanOrEqualTo: Timestamp.fromMillisecondsSinceEpoch(
                from,
              ),
            )
            .orderBy('updatedAt')
            .limit(batch)
            .get();
        if (snap.metadata.isFromCache) complete = false;
        if (await take(snap) < batch || cursor <= from) break;
        from = cursor;
      }
    }
    if (_closed) return;
    // Read from this phone's cache only (offline): fetch again later.
    if (!complete) return;

    final now = DateTime.now().millisecondsSinceEpoch;
    // Counted by the store as messages arrive (from here, live, or a send).
    final got = (await store.chat(chatId))?.got ?? st.got + fresh;
    final count = (_server[chatId] ?? thread).messageCount;
    var base = st.base;
    var missed = st.missed;
    if (!st.synced) {
      base = count - got - missed;
    } else {
      final missing = count - base - got - missed;
      final quiet = now - st.syncedAt >= _quiet.inMilliseconds;
      if (missing > 0 && quiet) {
        final at = oldestFresh != null
            ? DateTime.fromMillisecondsSinceEpoch(oldestFresh! - 1)
            : DateTime.now();
        await store.addMissedNote(chatId, missing, at);
        missed += missing;
      } else if (missing != 0) {
        // A message landed mid-fetch: recount from here.
        base = count - got - missed;
      }
    }
    await store.saveSync(
      chatId,
      cursor: cursor,
      synced: true,
      base: base,
      missed: missed,
      syncedAt: now,
    );
    _markCaughtUp(chatId);
    await _markDelivered(chatId, newestTheirs);
  }

  /// Asked the server for once each (per run), so one gone from the server
  /// isn't asked for again on every change. Only answers from the server
  /// count: a failed or offline ask is tried again next time.
  final _confirmAsked = <String>{};

  /// My messages the server took but that never came back to this phone
  /// (a fetch ran while they were still on their way, then moved past
  /// them): fetched by id, so they get their server time and ticks.
  Future<void> _confirmMine(String chatId) async {
    try {
      final mine = [
        for (final m in await store.unconfirmed(chatId))
          if (!_confirmAsked.contains(m.id)) m,
      ];
      for (var i = 0; i < mine.length && !_closed; i += 30) {
        final part = mine.sublist(i, math.min(i + 30, mine.length));
        final snap = await _messages(chatId)
            .where(FieldPath.documentId, whereIn: [for (final m in part) m.id])
            .get();
        final docs = [
          for (final d in snap.docs)
            if (!d.metadata.hasPendingWrites) (id: d.id, data: d.data()),
        ];
        if (docs.isNotEmpty) await store.ingest(chatId, docs);
        if (!snap.metadata.isFromCache) {
          // A message still waiting may yet be sent (Firestore keeps it):
          // asked again next time. One the server took but no longer has
          // isn't.
          _confirmAsked.addAll([
            for (final m in part)
              if (m.sent) m.id,
          ]);
        }
      }
    } catch (e) {
      dev.log('Sent messages not confirmed: $e', name: 'ChatSync');
    }
  }

  void _markCaughtUp(String chatId) {
    if (_caughtUp.add(chatId)) store.notify(chatId);
  }

  /// Two grey ticks for the other person: this phone has their messages up
  /// to [newest] (server time, ms). Skipped when the chat is on screen
  /// (it's being marked read) or nothing new arrived.
  Future<void> _markDelivered(String chatId, int newest) async {
    if (newest <= 0 || _isOnScreen(chatId)) return;
    final thread = _server[chatId];
    if (thread == null) return;
    final known = [
      chatMillis(thread.deliveredAt[me]),
      chatMillis(thread.readAt[me]),
    ].whereType<int>().fold(0, math.max);
    if (newest <= known) return;
    try {
      await _chats.doc(chatId).update({
        'deliveredAt.$me': Timestamp.fromMillisecondsSinceEpoch(newest),
      });
    } catch (e) {
      dev.log('Delivered not marked: $e', name: 'ChatSync');
    }
  }

  // ------------------------------------------------------- open chats

  /// Keeps [chatId] live while it's on screen; call [unwatch] after.
  Future<void> watch(String chatId) async {
    _watchers[chatId] = (_watchers[chatId] ?? 0) + 1;
    if (_live.containsKey(chatId)) return;
    // Catch up first, then listen from there (by the server's clock): only
    // what changes while it's open is read again.
    await catchUp(chatId);
    final st = await store.chat(chatId);
    if (_closed || (_watchers[chatId] ?? 0) == 0 || _live.containsKey(chatId)) {
      return;
    }
    final from = st?.cursor ?? 0;
    _live[chatId] = _messages(chatId)
        .where(
          'updatedAt',
          isGreaterThanOrEqualTo: Timestamp.fromMillisecondsSinceEpoch(from),
        )
        .snapshots()
        .listen(
          (snap) => _onLive(chatId, snap),
          onError: (Object e) =>
              dev.log('Live chat failed: $e', name: 'ChatSync'),
        );
  }

  void unwatch(String chatId) {
    final n = (_watchers[chatId] ?? 1) - 1;
    if (n > 0) {
      _watchers[chatId] = n;
      return;
    }
    _watchers.remove(chatId);
    _live.remove(chatId)?.cancel();
  }

  Future<void> _onLive(
    String chatId,
    QuerySnapshot<Map<String, dynamic>> snap,
  ) async {
    if (_closed || snap.metadata.isFromCache) return;
    final docs = [
      for (final c in snap.docChanges)
        if (c.type != DocumentChangeType.removed &&
            !c.doc.metadata.hasPendingWrites)
          (id: c.doc.id, data: c.doc.data() ?? const <String, dynamic>{}),
    ];
    if (docs.isEmpty) return;
    try {
      final st = await store.chat(chatId);
      await store.ingest(chatId, docs);
      var cursor = st?.cursor ?? 0;
      var newestTheirs = 0;
      for (final d in docs) {
        final updated = chatMillis(d.data['updatedAt']);
        if (updated != null) cursor = math.max(cursor, updated);
        final created = chatMillis(d.data['createdAt']);
        if (created != null && d.data['senderId'] != me) {
          newestTheirs = math.max(newestTheirs, created);
        }
      }
      // Moves the cursor only when already synced, so a first full fetch
      // still runs.
      if (st != null && st.synced) {
        await store.saveSync(chatId, cursor: cursor);
      }
      await _markDelivered(chatId, newestTheirs);
    } catch (e) {
      dev.log('Live messages not saved: $e', name: 'ChatSync');
    }
  }

  Future<void> dispose() async {
    _closed = true;
    await _chatsSub?.cancel();
    await _storeSub?.cancel();
    for (final s in _live.values) {
      await s.cancel();
    }
    _live.clear();
    await _threads.close();
  }

  /// [chatId]'s messages from this phone's history, a page at a time.
  /// Dispose it when done.
  ChatHistoryPager pager(String chatId, {int pageSize = 40}) =>
      ChatHistoryPager(this, chatId, pageSize: pageSize);
}

/// One chat's messages from the history, newest [pageSize] first, more as
/// you scroll up. Redrawn whenever the chat's history changes; while it
/// hasn't caught up with the server yet, [ChatMessages.fromCache] is true.
class ChatHistoryPager {
  ChatHistoryPager(this._sync, this.chatId, {this.pageSize = 40})
    : _limit = pageSize {
    _sub = _sync.store.changes.listen((id) {
      if (id == chatId) _load();
    });
    _load();
  }

  final ChatSync _sync;
  final String chatId;
  final int pageSize;
  int _limit;
  late final StreamSubscription<String> _sub;
  final _out = StreamController<ChatMessages>.broadcast();
  bool _closed = false;
  bool _loading = false;
  bool _reload = false;
  bool _hasMore = false;

  /// Every change to what's loaded.
  Stream<ChatMessages> get stream => _out.stream;

  /// What's loaded now; null until the first answer.
  ChatMessages? current;

  bool get hasMore => _hasMore;

  /// Loads [count] (default [pageSize]) older messages.
  void loadMore({int? count}) {
    if (_closed || !_hasMore) return;
    _limit += math.max(count ?? pageSize, 1);
    _load();
  }

  Future<void> _load() async {
    if (_closed) return;
    if (_loading) {
      _reload = true;
      return;
    }
    _loading = true;
    try {
      do {
        _reload = false;
        final limit = _limit;
        final newest = await _sync.store.newest(chatId, limit + 1);
        if (_closed) return;
        _hasMore = newest.length > limit;
        final items = newest.take(limit).toList().reversed.toList();
        current = ChatMessages(
          items,
          fromCache: !_sync.isCaughtUp(chatId),
          hasMore: _hasMore,
        );
        _out.add(current!);
      } while (_reload && !_closed);
    } catch (e) {
      dev.log('Chat history not read: $e', name: 'ChatSync');
      if (current == null && !_closed) {
        current = const ChatMessages([]);
        _out.add(current!);
      }
    } finally {
      _loading = false;
    }
  }

  void dispose() {
    _closed = true;
    _sub.cancel();
    _out.close();
  }
}
