import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:digital_munshi/models/chat_model.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// What this phone knows about one chat besides its messages.
class StoredChat {
  final String id;

  /// The chat document as last seen ([chatJson]).
  final Map<String, dynamic> data;

  /// The server closed it (the two no longer share a business).
  final bool archived;

  /// All of its messages on the server have been fetched once.
  final bool synced;

  /// The newest message change fetched (updatedAt, ms): the next fetch
  /// starts here.
  final int cursor;

  /// Messages received from the server, ever ([got]); the server's
  /// messageCount minus [base] is what should have arrived; [missed]
  /// were already noted as gone before they arrived.
  final int got;
  final int base;
  final int missed;

  /// When this phone last finished fetching from the server (its clock).
  final int syncedAt;

  /// "Clear chat": messages sent up to then (server time, ms) stay gone.
  final int clearedAt;

  const StoredChat({
    required this.id,
    required this.data,
    this.archived = false,
    this.synced = false,
    this.cursor = 0,
    this.got = 0,
    this.base = 0,
    this.missed = 0,
    this.syncedAt = 0,
    this.clearedAt = 0,
  });

  factory StoredChat._fromRow(Map<String, Object?> r) => StoredChat(
    id: r['id'] as String,
    data: Map<String, dynamic>.from(jsonDecode(r['data'] as String) as Map),
    archived: r['archived'] == 1,
    synced: r['synced'] == 1,
    cursor: r['cursor'] as int? ?? 0,
    got: r['got'] as int? ?? 0,
    base: r['base'] as int? ?? 0,
    missed: r['missed'] as int? ?? 0,
    syncedAt: r['synced_at'] as int? ?? 0,
    clearedAt: r['cleared_at'] as int? ?? 0,
  );

  ChatThread get thread =>
      ChatThread.fromMap(id, data).copyWith(archived: archived);
}

/// A message found by [ChatStore.search].
typedef ChatSearchHit = ({String chatId, ChatMessage message});

/// A message that arrived from the server for the first time.
typedef ChatArrival = ({String chatId, ChatMessage message});

/// Messages gone from this phone ([ids] null: the whole chat).
typedef ChatRemoval = ({String chatId, List<String>? ids});

/// This account's chat history on this phone: one SQLite database per
/// account (`chat_<uid>.db`), apart from the app's cache, so it survives
/// signing out and other accounts never see it.
///
/// Firestore only holds messages until they're delivered (30 days at most);
/// this is where they're kept.
class ChatStore {
  /// [shared]: false for work running on its own (a notification button,
  /// a background backup) while the app may have the history open. The
  /// database plugin hands everyone in the process the same connection, so
  /// closing a shared one would close the app's too.
  ChatStore(
    this.uid, {
    DatabaseFactory? factory,
    String? path,
    this.shared = true,
  }) : _factory = factory ?? databaseFactory,
       _path = path;

  final String uid;
  final bool shared;
  final DatabaseFactory _factory;
  final String? _path;
  Future<Database>? _open;
  bool _closed = false;

  /// Chat ids whose messages or details changed on this phone.
  final _changes = StreamController<String>.broadcast();
  Stream<String> get changes => _changes.stream;

  /// Messages new to this phone, from the server (for auto-download).
  final _arrivals = StreamController<List<ChatArrival>>.broadcast();
  Stream<List<ChatArrival>> get arrivals => _arrivals.stream;

  /// Messages deleted, hidden or cleared here (their media can go).
  final _removals = StreamController<ChatRemoval>.broadcast();
  Stream<ChatRemoval> get removals => _removals.stream;

  void _removed(String chatId, List<String>? ids) {
    if (_closed || (ids != null && ids.isEmpty)) return;
    _removals.add((chatId: chatId, ids: ids));
  }

  static const _version = 1;

  static String fileName(String uid) => 'chat_$uid.db';

  static Future<String> _defaultPath(String uid) async =>
      p.join(await getDatabasesPath(), fileName(uid));

  /// Deletes [uid]'s chat history from this phone (account deleted).
  static Future<void> deleteFor(String uid) async =>
      databaseFactory.deleteDatabase(await _defaultPath(uid));

  Future<Database> get _db async {
    final opening = _open ??= _openDb();
    final db = await opening;
    if (db.isOpen || _closed) return db;
    // Closed from elsewhere (a copy shared with other work): open it again
    // rather than fail every read and write from now on.
    if (identical(_open, opening)) _open = _openDb();
    return _open!;
  }

  Future<Database> _openDb() async => _factory.openDatabase(
    _path ?? await _defaultPath(uid),
    options: OpenDatabaseOptions(
      version: _version,
      singleInstance: shared,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE chats(
            id TEXT PRIMARY KEY,
            data TEXT NOT NULL,
            archived INTEGER NOT NULL DEFAULT 0,
            synced INTEGER NOT NULL DEFAULT 0,
            cursor INTEGER NOT NULL DEFAULT 0,
            got INTEGER NOT NULL DEFAULT 0,
            base INTEGER NOT NULL DEFAULT 0,
            missed INTEGER NOT NULL DEFAULT 0,
            synced_at INTEGER NOT NULL DEFAULT 0,
            cleared_at INTEGER NOT NULL DEFAULT 0
          )''');
        // created_at: server time, null until the server has it.
        // server: arrived from the server (not just written here).
        // keep: stays after the server lets it go (not disappearing).
        await db.execute('''
          CREATE TABLE messages(
            seq INTEGER PRIMARY KEY AUTOINCREMENT,
            id TEXT NOT NULL UNIQUE,
            chat_id TEXT NOT NULL,
            sender_id TEXT NOT NULL,
            created_at INTEGER,
            sent_at INTEGER NOT NULL,
            expire_at INTEGER,
            keep INTEGER NOT NULL DEFAULT 1,
            status TEXT NOT NULL,
            server INTEGER NOT NULL DEFAULT 0,
            hidden INTEGER NOT NULL DEFAULT 0,
            search TEXT NOT NULL DEFAULT '',
            data TEXT NOT NULL
          )''');
        await db.execute(
          'CREATE INDEX messages_by_chat ON messages(chat_id, created_at)',
        );
      },
    ),
  );

  void _changed(String chatId) {
    if (!_closed) _changes.add(chatId);
  }

  /// Tells listeners [chatId] changed (e.g. it finished syncing).
  void notify(String chatId) => _changed(chatId);

  Future<void> close() async {
    _closed = true;
    await _changes.close();
    await _arrivals.close();
    await _removals.close();
    final open = _open;
    _open = null;
    if (open != null) await (await open).close();
  }

  // ------------------------------------------------------------ chats

  Future<List<StoredChat>> chats() async {
    final rows = await (await _db).query('chats');
    return rows.map(StoredChat._fromRow).toList();
  }

  Future<StoredChat?> chat(String id) async {
    final rows = await (await _db).query(
      'chats',
      where: 'id = ?',
      whereArgs: [id],
    );
    return rows.isEmpty ? null : StoredChat._fromRow(rows.first);
  }

  /// Keeps the chat document as the server has it. A chat that comes back
  /// after being closed is fetched again from the start.
  Future<void> saveChat(String id, Map<String, dynamic> data) async {
    final db = await _db;
    final json = jsonEncode(chatJson(data));
    await db.transaction((tx) async {
      final rows = await tx.query(
        'chats',
        columns: ['archived'],
        where: 'id = ?',
        whereArgs: [id],
      );
      if (rows.isEmpty) {
        await tx.insert('chats', {'id': id, 'data': json});
      } else {
        await tx.update(
          'chats',
          {
            'data': json,
            if (rows.first['archived'] == 1) ...{'archived': 0, 'synced': 0},
          },
          where: 'id = ?',
          whereArgs: [id],
        );
      }
    });
    _changed(id);
  }

  /// The server closed these chats: keep them, read only.
  Future<void> archive(Iterable<String> ids) async {
    final db = await _db;
    for (final id in ids) {
      await db.update(
        'chats',
        {'archived': 1},
        where: 'id = ? AND archived = 0',
        whereArgs: [id],
      );
      _changed(id);
    }
  }

  /// Records how far fetching from the server got.
  Future<void> saveSync(
    String id, {
    int? cursor,
    bool? synced,
    int? got,
    int? base,
    int? missed,
    int? syncedAt,
  }) async {
    final values = {
      'cursor': ?cursor,
      if (synced != null) 'synced': synced ? 1 : 0,
      'got': ?got,
      'base': ?base,
      'missed': ?missed,
      'synced_at': ?syncedAt,
    };
    if (values.isEmpty) return;
    await (await _db).update('chats', values, where: 'id = ?', whereArgs: [id]);
  }

  /// Removes a chat and its history from this phone.
  Future<void> deleteChat(String id) async {
    final db = await _db;
    await db.transaction((tx) async {
      await tx.delete('messages', where: 'chat_id = ?', whereArgs: [id]);
      await tx.delete('chats', where: 'id = ?', whereArgs: [id]);
    });
    _changed(id);
    _removed(id, null);
  }

  // ---------------------------------------------------------- messages

  static String _searchText(Map<String, dynamic> m) {
    if (m['deletedAt'] != null) return '';
    final parts = [
      m['text'],
      (m['product'] as Map?)?['title'],
      (m['file'] as Map?)?['name'],
    ];
    return parts.whereType<String>().join(' ').toLowerCase();
  }

  static Map<String, Object?> _row(
    String chatId,
    String id,
    Map<String, dynamic> json,
    ChatSendStatus status,
  ) {
    final m = ChatMessage.fromMap(id, json);
    return {
      'id': id,
      'chat_id': chatId,
      'sender_id': m.senderId,
      'created_at': m.createdAt?.millisecondsSinceEpoch,
      'sent_at': m.sentAt.millisecondsSinceEpoch,
      // When it goes from this phone (disappearing), or from the server.
      'expire_at': (m.disappearsAt ?? m.expireAt)?.millisecondsSinceEpoch,
      'keep': m.disappears ? 0 : 1,
      'status': status.name,
      'search': _searchText(json),
      'data': jsonEncode(json),
    };
  }

  /// How long a message of mine may still be on its way before it's looked
  /// for on the server (the app may have closed before it heard back).
  static const pendingGrace = Duration(minutes: 2);

  /// My messages in [chatId] the server hasn't sent back yet, oldest first:
  /// ones it took ([sent]: no server time yet, so no ticks past one), and
  /// ones still marked waiting after [pendingGrace] (the app closed before
  /// the server answered; Firestore may have sent them since).
  Future<List<({String id, bool sent})>> unconfirmed(
    String chatId, {
    DateTime? now,
    int limit = 30,
  }) async {
    final before = (now ?? DateTime.now()).subtract(pendingGrace);
    final rows = await (await _db).query(
      'messages',
      columns: ['id', 'status'],
      where:
          'chat_id = ? AND sender_id = ? AND server = 0 AND '
          '(status = ? OR (status = ? AND sent_at <= ?))',
      whereArgs: [
        chatId,
        uid,
        ChatSendStatus.sent.name,
        ChatSendStatus.pending.name,
        before.millisecondsSinceEpoch,
      ],
      orderBy: 'seq',
      limit: limit,
    );
    return [
      for (final r in rows)
        (id: r['id'] as String, sent: r['status'] == ChatSendStatus.sent.name),
    ];
  }

  /// Whether message [id] is stored here (shown or hidden).
  Future<bool> hasMessage(String id) async {
    final rows = await (await _db).query(
      'messages',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  /// Stores messages from the server (Firestore documents as [chatJson]):
  /// new ones are added, known ones replaced. Hidden ones stay hidden, and
  /// ones sent before the chat was cleared stay gone. Returns how many
  /// arrived from the server for the first time, and adds them to the
  /// chat's received count ([StoredChat.got]).
  Future<int> ingest(
    String chatId,
    List<({String id, Map<String, dynamic> data})> docs,
  ) async {
    if (docs.isEmpty) return 0;
    final db = await _db;
    var fresh = 0;
    final arrived = <ChatArrival>[];
    final deleted = <String>[];
    await db.transaction((tx) async {
      final chat = await tx.query(
        'chats',
        columns: ['cleared_at'],
        where: 'id = ?',
        whereArgs: [chatId],
      );
      final clearedAt = chat.isEmpty ? 0 : chat.first['cleared_at'] as int;
      for (final d in docs) {
        final json = chatJson(d.data) as Map<String, dynamic>;
        final row = _row(chatId, d.id, json, ChatSendStatus.sent);
        final existing = await tx.query(
          'messages',
          columns: ['server'],
          where: 'id = ?',
          whereArgs: [d.id],
        );
        if (existing.isEmpty || existing.first['server'] != 1) fresh++;
        if (json['deletedAt'] != null) deleted.add(d.id);
        if (existing.isNotEmpty) {
          await tx.update(
            'messages',
            {...row, 'server': 1},
            where: 'id = ?',
            whereArgs: [d.id],
          );
          continue;
        }
        final created = row['created_at'] as int?;
        if (created != null && created <= clearedAt) continue;
        await tx.insert('messages', {...row, 'server': 1});
        if (json['deletedAt'] == null) {
          arrived.add((
            chatId: chatId,
            message: ChatMessage.fromMap(d.id, json),
          ));
        }
      }
      // Counted here, in the same transaction, so fetches running side by
      // side can't lose each other's count.
      if (fresh > 0) {
        await tx.rawUpdate('UPDATE chats SET got = got + ? WHERE id = ?', [
          fresh,
          chatId,
        ]);
      }
    });
    _changed(chatId);
    _removed(chatId, deleted);
    if (arrived.isNotEmpty && !_closed) _arrivals.add(arrived);
    return fresh;
  }

  /// A message I just wrote, shown at once with a clock until it's sent.
  Future<void> addPending(String chatId, Map<String, dynamic> doc) async {
    final id = doc['id'] as String;
    final json = chatJson(doc) as Map<String, dynamic>;
    await (await _db).insert(
      'messages',
      _row(chatId, id, json, ChatSendStatus.pending),
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    _changed(chatId);
  }

  /// My message reached the server, or was refused. Only for messages
  /// the server hasn't sent back yet (those are already up to date).
  Future<void> setStatus(
    String chatId,
    String id,
    ChatSendStatus status,
  ) async {
    final n = await (await _db).update(
      'messages',
      {'status': status.name},
      where: 'id = ? AND server = 0',
      whereArgs: [id],
    );
    if (n > 0) _changed(chatId);
  }

  /// Applies [changes] to a stored message at once (an edit or delete of
  /// mine), before the server sends it back.
  Future<void> patch(
    String chatId,
    String id,
    Map<String, Object?> changes,
  ) async {
    final db = await _db;
    final rows = await db.query(
      'messages',
      columns: ['data', 'status'],
      where: 'id = ?',
      whereArgs: [id],
    );
    if (rows.isEmpty) return;
    final json = Map<String, dynamic>.from(
      jsonDecode(rows.first['data'] as String) as Map,
    );
    changes.forEach((k, v) {
      if (v == null) {
        json.remove(k);
      } else {
        json[k] = chatJson(v);
      }
    });
    final row = _row(
      chatId,
      id,
      json,
      ChatSendStatus.values.byName(rows.first['status'] as String),
    );
    await db.update(
      'messages',
      {'search': row['search'], 'data': row['data']},
      where: 'id = ?',
      whereArgs: [id],
    );
    _changed(chatId);
  }

  /// Removes one message from this phone (mine, refused by the server).
  Future<void> deleteMessage(String chatId, String id) async {
    await (await _db).delete(
      'messages',
      where: 'id = ? AND chat_id = ?',
      whereArgs: [id, chatId],
    );
    _changed(chatId);
    _removed(chatId, [id]);
  }

  /// "Delete for me": hidden on this phone only.
  Future<void> hide(String chatId, Iterable<String> ids) async {
    final db = await _db;
    final batch = db.batch();
    for (final id in ids) {
      batch.update(
        'messages',
        {'hidden': 1},
        where: 'id = ? AND chat_id = ?',
        whereArgs: [id, chatId],
      );
    }
    await batch.commit(noResult: true);
    _changed(chatId);
    _removed(chatId, ids.toList());
  }

  /// "Clear chat": empties it on this phone. Messages still on the server
  /// don't come back; my messages still on their way stay.
  Future<void> clear(String chatId) async {
    final db = await _db;
    final ids = <String>[];
    await db.transaction((tx) async {
      // By the server's clock (the newest message's time), so a phone
      // clock set wrong can't hide messages sent after.
      final newest = await tx.rawQuery(
        'SELECT MAX(created_at) AS t FROM messages WHERE chat_id = ?',
        [chatId],
      );
      final t = newest.first['t'] as int?;
      if (t != null) {
        await tx.rawUpdate(
          'UPDATE chats SET cleared_at = MAX(cleared_at, ?) WHERE id = ?',
          [t, chatId],
        );
      }
      final rows = await tx.query(
        'messages',
        columns: ['id'],
        where: "chat_id = ? AND status != 'pending'",
        whereArgs: [chatId],
      );
      ids.addAll(rows.map((r) => r['id'] as String));
      await tx.delete(
        'messages',
        where: "chat_id = ? AND status != 'pending'",
        whereArgs: [chatId],
      );
    });
    _changed(chatId);
    _removed(chatId, ids);
  }

  /// Removes disappearing messages past their time.
  Future<void> purgeGone(DateTime now) async {
    final db = await _db;
    final gone = await db.query(
      'messages',
      columns: ['id', 'chat_id'],
      where: 'keep = 0 AND expire_at <= ?',
      whereArgs: [now.millisecondsSinceEpoch],
    );
    if (gone.isEmpty) return;
    await db.delete(
      'messages',
      where: 'keep = 0 AND expire_at <= ?',
      whereArgs: [now.millisecondsSinceEpoch],
    );
    final byChat = <String, List<String>>{};
    for (final r in gone) {
      (byChat[r['chat_id'] as String] ??= []).add(r['id'] as String);
    }
    byChat.forEach((chatId, ids) {
      _changed(chatId);
      _removed(chatId, ids);
    });
  }

  /// Newest first: messages still waiting to go out last of all (as they
  /// were sent), everything else by the server's time, or the sender's
  /// clock while the server's isn't known. (Not "no server time first": a
  /// message whose server copy never came back would stay at the bottom,
  /// and be the chat's latest, for good.)
  static const _newestFirst =
      "status = 'pending' DESC, COALESCE(created_at, sent_at) DESC, seq DESC";

  static ChatMessage _message(Map<String, Object?> r) => ChatMessage.fromMap(
    r['id'] as String,
    Map<String, dynamic>.from(jsonDecode(r['data'] as String) as Map),
    status: ChatSendStatus.values.byName(r['status'] as String),
  );

  /// The newest [limit] messages shown in [chatId], newest first.
  Future<List<ChatMessage>> newest(String chatId, int limit) async {
    final rows = await (await _db).query(
      'messages',
      columns: ['id', 'status', 'data'],
      where: 'chat_id = ? AND hidden = 0',
      whereArgs: [chatId],
      orderBy: _newestFirst,
      limit: limit,
    );
    return rows.map(_message).toList();
  }

  /// The latest message shown in [chatId] at [now], or null.
  Future<ChatMessage?> latest(String chatId, DateTime now) async {
    final rows = await (await _db).query(
      'messages',
      columns: ['id', 'status', 'data'],
      where: 'chat_id = ? AND hidden = 0 AND (keep = 1 OR expire_at > ?)',
      whereArgs: [chatId, now.millisecondsSinceEpoch],
      orderBy: _newestFirst,
      limit: 1,
    );
    return rows.isEmpty ? null : _message(rows.first);
  }

  /// Messages whose text, product or document name contains [query]
  /// (any case), newest first.
  Future<List<ChatSearchHit>> search(String query, {int limit = 60}) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final like =
        '%${q.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_')}%';
    final rows = await (await _db).query(
      'messages',
      columns: ['id', 'chat_id', 'status', 'data'],
      where: r"hidden = 0 AND search LIKE ? ESCAPE '\'",
      whereArgs: [like],
      orderBy: _newestFirst,
      limit: math.max(limit, 1),
    );
    return [
      for (final r in rows)
        (chatId: r['chat_id'] as String, message: _message(r)),
    ];
  }

  // ------------------------------------------------------------ backup

  /// The version of [dump]'s format.
  static const dumpVersion = 1;

  /// Writes this account's whole history to [to] for a backup: gzipped
  /// JSON lines, a header then every chat and message row as stored. Read
  /// in one transaction, so it's a consistent snapshot. Returns how many
  /// messages it holds.
  Future<int> dump(File to) async {
    final db = await _db;
    final sink = to.openWrite();
    final gz = gzip.encoder.startChunkedConversion(sink);
    var messages = 0;
    void line(Map<String, Object?> row) =>
        gz.add(utf8.encode('${jsonEncode(row)}\n'));
    try {
      await db.transaction((tx) async {
        line({'t': 'header', 'v': dumpVersion, 'uid': uid});
        for (final r in await tx.query('chats')) {
          line({'t': 'chat', ...r});
        }
        // In pages, so a long history doesn't sit in memory at once.
        var after = 0;
        while (true) {
          final rows = await tx.query(
            'messages',
            where: 'seq > ?',
            whereArgs: [after],
            orderBy: 'seq',
            limit: 500,
          );
          if (rows.isEmpty) break;
          for (final r in rows) {
            line({'t': 'message', ...r}..remove('seq'));
          }
          messages += rows.length;
          after = rows.last['seq'] as int;
        }
      });
    } finally {
      gz.close();
      await sink.close();
    }
    return messages;
  }

  /// Adds a backup's history (written by [dump], for this account) to the
  /// phone's, without duplicates:
  /// - a message already here stays as it is (the server's copy wins);
  /// - a chat new to this phone comes in closed and not fetched yet, so if
  ///   the server still has it, its last 30 days are fetched in full and
  ///   replace the backup's copies;
  /// - disappearing messages past their time, messages that never got
  ///   sent, and ones from before a chat was cleared here are left out.
  ///
  /// Throws [FormatException] for a file that isn't this account's history.
  Future<({int chats, int messages})> restore(
    File from, {
    DateTime? now,
  }) async {
    final at = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final db = await _db;
    final touched = <String>{};
    var chats = 0;
    var messages = 0;
    final lines = from
        .openRead()
        .transform(gzip.decoder)
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    await db.transaction((tx) async {
      final clearedAt = <String, int>{
        for (final r in await tx.query('chats', columns: ['id', 'cleared_at']))
          r['id'] as String: r['cleared_at'] as int,
      };
      final before = Sqflite.firstIntValue(
        await tx.rawQuery('SELECT COUNT(*) FROM messages'),
      )!;
      var header = false;
      var batch = tx.batch();
      var pending = 0;
      await for (final line in lines) {
        if (line.isEmpty) continue;
        final row = Map<String, Object?>.from(jsonDecode(line) as Map);
        final kind = row.remove('t');
        if (!header) {
          if (kind != 'header' ||
              row['uid'] != uid ||
              (row['v'] as num? ?? 0) > dumpVersion) {
            throw const FormatException('Not this account\'s chat history');
          }
          header = true;
          continue;
        }
        if (kind == 'chat') {
          final id = row['id'] as String;
          touched.add(id);
          if (clearedAt.containsKey(id)) continue; // the phone's stays
          clearedAt[id] = (row['cleared_at'] as num? ?? 0).toInt();
          await tx.insert('chats', {
            'id': id,
            'data': row['data'],
            'cleared_at': clearedAt[id],
            'archived': 1,
          });
          chats++;
        } else if (kind == 'message') {
          final chatId = row['chat_id'] as String?;
          if (chatId == null || !clearedAt.containsKey(chatId)) continue;
          if (row['status'] != ChatSendStatus.sent.name) continue;
          final expireAt = (row['expire_at'] as num?)?.toInt();
          if (row['keep'] == 0 && expireAt != null && expireAt <= at) {
            continue;
          }
          final created = (row['created_at'] as num?)?.toInt();
          if (created != null && created <= clearedAt[chatId]!) continue;
          batch.insert(
            'messages',
            row,
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
          touched.add(chatId);
          if (++pending >= 500) {
            await batch.commit(noResult: true);
            batch = tx.batch();
            pending = 0;
          }
        }
      }
      if (!header) throw const FormatException('Empty chat history');
      if (pending > 0) await batch.commit(noResult: true);
      messages =
          Sqflite.firstIntValue(
            await tx.rawQuery('SELECT COUNT(*) FROM messages'),
          )! -
          before;
    });
    touched.forEach(_changed);
    return (chats: chats, messages: messages);
  }

  /// Which of [ids] are stored and not hidden here.
  Future<Set<String>> visible(Iterable<String> ids) async {
    final out = <String>{};
    final list = ids.toList();
    final db = await _db;
    for (var i = 0; i < list.length; i += 500) {
      final part = list.sublist(i, math.min(i + 500, list.length));
      final rows = await db.query(
        'messages',
        columns: ['id'],
        where:
            'hidden = 0 AND id IN (${List.filled(part.length, '?').join(',')})',
        whereArgs: part,
      );
      out.addAll(rows.map((r) => r['id'] as String));
    }
    return out;
  }

  /// A local note in [chatId]: [count] messages disappeared before they
  /// reached this phone. Placed at [at] (server time).
  Future<void> addMissedNote(String chatId, int count, DateTime at) async {
    final id = 'missed-${at.millisecondsSinceEpoch}';
    final json = <String, dynamic>{
      'id': id,
      'senderId': '',
      'type': ChatMessageType.system,
      'event': ChatEvent.missed,
      'missed': count,
      'text': '',
      'createdAt': at.millisecondsSinceEpoch,
      'sentAt': at.millisecondsSinceEpoch,
    };
    await (await _db).insert('messages', {
      ..._row(chatId, id, json, ChatSendStatus.sent),
      'server': 1,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    _changed(chatId);
  }
}
