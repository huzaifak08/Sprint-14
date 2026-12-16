import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:digital_munshi/cache/chat/chat_store.dart';
import 'package:digital_munshi/services/chat_backup/backup_crypto.dart';
import 'package:digital_munshi/services/chat_backup/backup_remote.dart';
import 'package:digital_munshi/services/chat_media.dart';

/// What's needed to open a backup: how the wrapping key is made, and the
/// data key wrapped by it. Kept in the plain part of the manifest.
class BackupHeader {
  final BackupKdf kdf;

  /// The data key, sealed with the wrapping key (base64).
  final String wrappedKey;

  const BackupHeader({required this.kdf, required this.wrappedKey});

  /// A new backup's header: [dataKey] wrapped by what [secret] makes.
  static Future<BackupHeader> create({
    required String uid,
    required List<int> dataKey,
    required String secret,
    required BackupKdf kdf,
  }) async {
    final wrapping = await BackupCrypto.wrappingKey(secret, kdf);
    final sealed = await BackupCrypto.seal(
      dataKey,
      wrapping,
      aad: _keyAad(uid),
    );
    return BackupHeader(kdf: kdf, wrappedKey: base64Encode(sealed));
  }

  /// The data key, if [secret] is right. Throws [BackupKeyError].
  Future<Uint8List> unwrap(String uid, String secret) async {
    final wrapping = await BackupCrypto.wrappingKey(secret, kdf);
    return BackupCrypto.open(
      base64Decode(wrappedKey),
      wrapping,
      aad: _keyAad(uid),
    );
  }

  static String _keyAad(String uid) => 'chat-backup-key:$uid';

  Map<String, dynamic> toJson() => {
    'kdf': kdf.toJson(),
    'wrappedKey': wrappedKey,
  };

  factory BackupHeader.fromJson(Map<String, dynamic> j) => BackupHeader(
    kdf: BackupKdf.fromJson(Map<String, dynamic>.from(j['kdf'] as Map)),
    wrappedKey: j['wrappedKey'] as String,
  );
}

/// A backup's manifest on Drive: the plain [header], and the [index] of
/// what's in it (encrypted, as it names chats and messages).
class BackupManifest {
  static const version = 1;

  final String uid;
  final BackupHeader header;
  final int updatedAt;

  /// Sealed [BackupIndex] (base64), or null for a backup with nothing in
  /// it yet.
  final String? index;

  const BackupManifest({
    required this.uid,
    required this.header,
    required this.updatedAt,
    this.index,
  });

  static String fileName(String uid) => 'chat-backup-$uid.json';

  Map<String, dynamic> toJson() => {
    'v': version,
    'uid': uid,
    'updatedAt': updatedAt,
    ...header.toJson(),
    'index': ?index,
  };

  factory BackupManifest.fromJson(Map<String, dynamic> j) => BackupManifest(
    uid: j['uid'] as String,
    header: BackupHeader.fromJson(j),
    updatedAt: (j['updatedAt'] as num?)?.toInt() ?? 0,
    index: j['index'] as String?,
  );
}

/// One file in a backup.
typedef IndexedFile = ({String id, String name, int bytes});

/// One media file in a backup.
typedef IndexedMedia = ({
  String chatId,
  String fileName,
  String id,
  String name,
  int bytes,
});

/// What a backup holds: the history snapshot and each message's media.
class BackupIndex {
  IndexedFile? history;
  int messages;
  int at;
  final Map<String, IndexedMedia> media;

  BackupIndex({
    this.history,
    this.messages = 0,
    this.at = 0,
    Map<String, IndexedMedia>? media,
  }) : media = media ?? {};

  int get bytes =>
      (history?.bytes ?? 0) + media.values.fold(0, (s, m) => s + m.bytes);

  static String aad(String uid) => 'chat-backup-index:$uid';

  Map<String, dynamic> toJson() => {
    'history': ?(history == null
        ? null
        : {'id': history!.id, 'name': history!.name, 'bytes': history!.bytes}),
    'messages': messages,
    'at': at,
    'media': {
      for (final e in media.entries)
        e.key: {
          'chat': e.value.chatId,
          'file': e.value.fileName,
          'id': e.value.id,
          'name': e.value.name,
          'bytes': e.value.bytes,
        },
    },
  };

  factory BackupIndex.fromJson(Map<String, dynamic> j) {
    final h = j['history'] as Map?;
    return BackupIndex(
      history: h == null
          ? null
          : (
              id: h['id'] as String,
              name: h['name'] as String,
              bytes: (h['bytes'] as num).toInt(),
            ),
      messages: (j['messages'] as num?)?.toInt() ?? 0,
      at: (j['at'] as num?)?.toInt() ?? 0,
      media: {
        for (final e in ((j['media'] as Map?) ?? const {}).entries)
          e.key as String: (
            chatId: e.value['chat'] as String,
            fileName: e.value['file'] as String,
            id: e.value['id'] as String,
            name: e.value['name'] as String,
            bytes: (e.value['bytes'] as num).toInt(),
          ),
      },
    );
  }

  Future<String> seal(String uid, List<int> key) async => base64Encode(
    await BackupCrypto.seal(
      utf8.encode(jsonEncode(toJson())),
      key,
      aad: aad(uid),
    ),
  );

  static Future<BackupIndex> open(
    String uid,
    String sealed,
    List<int> key,
  ) async => BackupIndex.fromJson(
    jsonDecode(
          utf8.decode(
            await BackupCrypto.open(base64Decode(sealed), key, aad: aad(uid)),
          ),
        )
        as Map<String, dynamic>,
  );
}

/// The backup on Drive was set up again with another password or key (on
/// another phone): this phone's key no longer matches.
class BackupKeyChanged implements Exception {
  const BackupKeyChanged();
}

/// How far a backup run is: bytes uploaded of those to upload.
typedef BackupProgress = ({int done, int total});

/// What a finished backup holds.
typedef BackupResult = ({int bytes, int messages, int uploaded, int files});

/// Makes one backup: the whole history again (small), then only the media
/// not backed up yet; media no longer on the phone leaves the backup too.
class ChatBackupEngine {
  ChatBackupEngine({
    required this.uid,
    required this.store,
    required this.mediaRoot,
    required this.remote,
    required this.header,
    required this.dataKey,
    required this.temp,
    this.includeVideos = false,
    this.onProgress,
    this.saveEvery = 25,
  });

  final String uid;
  final ChatStore store;
  final Directory mediaRoot;
  final BackupRemote remote;
  final BackupHeader header;
  final List<int> dataKey;
  final Directory temp;
  final bool includeVideos;
  final void Function(BackupProgress progress)? onProgress;

  /// Uploads between saves of the manifest (an interrupted backup keeps
  /// what it already uploaded).
  final int saveEvery;

  String get _prefix => '$uid-';
  String _newName(String kind) =>
      '$_prefix$kind-${base64Url.encode(BackupCrypto.randomBytes(12))}.bin';

  Future<BackupResult> run() async {
    await temp.create(recursive: true);
    final files = await remote.list();
    final byName = {for (final f in files) f.name: f};
    final manifestName = BackupManifest.fileName(uid);
    final existing = byName[manifestName];

    var index = BackupIndex();
    if (existing != null) {
      final manifest = await _readManifest(existing.id);
      if (manifest.header.wrappedKey != header.wrappedKey) {
        throw const BackupKeyChanged();
      }
      if (manifest.index case final sealed?) {
        index = await BackupIndex.open(uid, sealed, dataKey);
      }
    }
    // Only files the index still points at, and that are really there.
    final live = {for (final f in files) f.id};
    index.media.removeWhere((_, m) => !live.contains(m.id));
    if (index.history != null && !live.contains(index.history!.id)) {
      index.history = null;
    }

    final local = await _localMedia();
    final toUpload = [
      for (final e in local.entries)
        if (!index.media.containsKey(e.key)) e,
    ];
    final historyFile = File('${temp.path}/history.jsonl.gz');
    final messages = await store.dump(historyFile);
    final total =
        await historyFile.length() +
        await _sum(toUpload.map((e) => e.value.file));
    var done = 0;
    onProgress?.call((done: 0, total: total));

    String? manifestId = existing?.id;
    final stale = <String>[]; // remote ids to delete once the manifest is saved
    Future<void> save() async {
      final manifest = BackupManifest(
        uid: uid,
        header: header,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        index: await index.seal(uid, dataKey),
      );
      final f = File('${temp.path}/manifest.json');
      await f.writeAsString(jsonEncode(manifest.toJson()));
      manifestId = await remote.upload(manifestName, f, replaceId: manifestId);
      await f.delete();
    }

    // The history first: it's what matters most.
    final historyName = _newName('h');
    final historyBytes = await _upload(historyName, historyFile);
    await historyFile.delete();
    if (index.history case final old?) stale.add(old.id);
    index
      ..history = (
        id: historyBytes.id,
        name: historyName,
        bytes: historyBytes.bytes,
      )
      ..messages = messages
      ..at = DateTime.now().millisecondsSinceEpoch;
    done += historyBytes.plain;
    onProgress?.call((done: done, total: total));
    await save();

    var sinceSave = 0;
    for (final e in toUpload) {
      final name = _newName('m');
      final up = await _upload(name, e.value.file);
      index.media[e.key] = (
        chatId: e.value.chatId,
        fileName: e.value.fileName,
        id: up.id,
        name: name,
        bytes: up.bytes,
      );
      done += up.plain;
      onProgress?.call((done: done, total: total));
      if (++sinceSave >= saveEvery) {
        sinceSave = 0;
        await save();
      }
    }

    // Media gone from the phone (or videos no longer included) leaves too.
    final gone = [
      for (final e in index.media.entries)
        if (!local.containsKey(e.key)) e.key,
    ];
    for (final id in gone) {
      stale.add(index.media.remove(id)!.id);
    }
    await save();

    // Clean up: replaced files, and leftovers of interrupted backups.
    final kept = {
      manifestId,
      index.history?.id,
      for (final m in index.media.values) m.id,
    };
    for (final f in files) {
      if (f.name.startsWith(_prefix) && !kept.contains(f.id)) stale.add(f.id);
    }
    for (final id in stale.toSet()) {
      try {
        await remote.delete(id);
      } catch (_) {} // swept again next time
    }
    return (
      bytes: index.bytes,
      messages: messages,
      uploaded: toUpload.length + 1,
      files: index.media.length + 1,
    );
  }

  Future<BackupManifest> _readManifest(String id) async {
    final f = File('${temp.path}/manifest-in.json');
    await remote.download(id, f);
    try {
      return BackupManifest.fromJson(
        jsonDecode(await f.readAsString()) as Map<String, dynamic>,
      );
    } finally {
      await f.delete().catchError((_) => f);
    }
  }

  /// Encrypts and uploads [file] as [name].
  Future<({String id, int bytes, int plain})> _upload(
    String name,
    File file,
  ) async {
    final sealed = File('${temp.path}/$name');
    await BackupCrypto.encryptFile(file, sealed, dataKey, tag: name);
    try {
      final plain = await file.length();
      final bytes = await sealed.length();
      final id = await remote.upload(name, sealed);
      return (id: id, bytes: bytes, plain: plain);
    } finally {
      await sealed.delete().catchError((_) => sealed);
    }
  }

  static Future<int> _sum(Iterable<File> files) async {
    var n = 0;
    for (final f in files) {
      n += await f.length();
    }
    return n;
  }

  /// The media on the phone, by message id (videos only if included).
  Future<Map<String, ({String chatId, String fileName, File file})>>
  _localMedia() async {
    final out = <String, ({String chatId, String fileName, File file})>{};
    if (!await mediaRoot.exists()) return out;
    await for (final chat in mediaRoot.list()) {
      if (chat is! Directory) continue;
      final chatId = _last(chat.path);
      await for (final msg in chat.list()) {
        if (msg is! Directory) continue;
        await for (final f in msg.list()) {
          if (f is! File || f.path.endsWith('.part')) continue;
          final name = _last(f.path);
          if (!includeVideos && name == ChatMediaRef.videoName) continue;
          out[_last(msg.path)] = (chatId: chatId, fileName: name, file: f);
        }
      }
    }
    return out;
  }

  static String _last(String path) =>
      path.split(RegExp(r'[\\/]')).where((s) => s.isNotEmpty).last;
}

/// There's no backup for this account on the linked Drive.
class NoBackupFound implements Exception {
  const NoBackupFound();
}

/// Brings a backup back: the history first (quick), then the media.
class ChatRestoreEngine {
  ChatRestoreEngine({
    required this.uid,
    required this.store,
    required this.remote,
    required this.dataKey,
    required this.temp,
  });

  final String uid;
  final ChatStore store;
  final BackupRemote remote;
  final List<int> dataKey;
  final Directory temp;

  List<RemoteFile>? _files;
  Future<List<RemoteFile>> _list() async => _files ??= await remote.list();

  /// The backup's manifest and index. Throws [NoBackupFound], or
  /// [BackupKeyChanged] if [dataKey] doesn't open it (set up again since).
  /// A file of the backup that won't open later ([BackupKeyError] from
  /// [restoreHistory]) is damage, not a new key.
  Future<(BackupManifest, BackupIndex)> read() async {
    await temp.create(recursive: true);
    final name = BackupManifest.fileName(uid);
    final file = (await _list()).where((f) => f.name == name).firstOrNull;
    if (file == null) throw const NoBackupFound();
    final f = File('${temp.path}/manifest-in.json');
    await remote.download(file.id, f);
    final BackupManifest manifest;
    try {
      manifest = BackupManifest.fromJson(
        jsonDecode(await f.readAsString()) as Map<String, dynamic>,
      );
    } finally {
      await f.delete().catchError((_) => f);
    }
    final sealed = manifest.index;
    if (sealed == null) return (manifest, BackupIndex());
    try {
      return (manifest, await BackupIndex.open(uid, sealed, dataKey));
    } on BackupKeyError {
      throw const BackupKeyChanged();
    }
  }

  /// Adds the backup's history to [store]. Returns what was added.
  Future<({int chats, int messages})> restoreHistory(
    BackupIndex index, {
    DateTime? now,
  }) async {
    final history = index.history;
    if (history == null) return (chats: 0, messages: 0);
    await temp.create(recursive: true);
    final sealed = File('${temp.path}/${history.name}');
    final plain = File('${temp.path}/history-in.jsonl.gz');
    try {
      await remote.download(history.id, sealed);
      await BackupCrypto.decryptFile(sealed, plain, dataKey, tag: history.name);
      return await store.restore(plain, now: now);
    } finally {
      await sealed.delete().catchError((_) => sealed);
      await plain.delete().catchError((_) => plain);
    }
  }

  /// Puts the backup's media for messages on this phone into [mediaRoot]
  /// (as the backup engine reads it), skipping files already there;
  /// [onFile] hears of each one. Stops at the first failure to download
  /// (no connection: run again later, it carries on); a file that won't
  /// decrypt is skipped. Returns true once everything was tried.
  Future<bool> restoreMedia(
    BackupIndex index, {
    required Directory mediaRoot,
    void Function(String chatId, String messageId, File file)? onFile,
    void Function(BackupProgress progress)? onProgress,
  }) async {
    await temp.create(recursive: true);
    final live = {for (final f in await _list()) f.id};
    final wanted = await store.visible(index.media.keys);
    final todo = [
      for (final e in index.media.entries)
        if (live.contains(e.value.id) && wanted.contains(e.key)) e,
    ];
    final total = todo.fold(0, (s, e) => s + e.value.bytes);
    var done = 0;
    onProgress?.call((done: 0, total: total));
    for (final e in todo) {
      final m = e.value;
      final dir = Directory('${mediaRoot.path}/${m.chatId}/${e.key}');
      final target = File('${dir.path}/${m.fileName}');
      if (!await _hasFile(dir)) {
        final sealed = File('${temp.path}/${m.name}');
        final part = File('${target.path}.part');
        try {
          await remote.download(m.id, sealed);
          await dir.create(recursive: true);
          await BackupCrypto.decryptFile(sealed, part, dataKey, tag: m.name);
          await part.rename(target.path);
          onFile?.call(m.chatId, e.key, target);
        } catch (e) {
          if (e is BackupKeyError || e is FormatException) {
            await part.delete().catchError((_) => part); // damaged: skip it
            done += m.bytes;
            continue;
          }
          await part.delete().catchError((_) => part);
          return false;
        } finally {
          await sealed.delete().catchError((_) => sealed);
        }
      }
      done += m.bytes;
      onProgress?.call((done: done, total: total));
    }
    return true;
  }

  static Future<bool> _hasFile(Directory dir) async {
    if (!await dir.exists()) return false;
    await for (final f in dir.list()) {
      if (f is File && !f.path.endsWith('.part')) return true;
    }
    return false;
  }
}
