import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:io';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';
import 'package:digital_munshi/cache/chat/chat_store.dart';
import 'package:digital_munshi/services/chat_backup/backup_crypto.dart';
import 'package:digital_munshi/services/chat_backup/backup_engine.dart';
import 'package:digital_munshi/services/chat_backup/backup_remote.dart';
import 'package:digital_munshi/services/chat_media.dart';
import 'package:digital_munshi/services/google_client.dart';

/// How often chats are backed up by themselves.
enum BackupFrequency {
  off('Off', null),
  daily('Daily', Duration(days: 1)),
  weekly('Weekly', Duration(days: 7)),
  monthly('Monthly', Duration(days: 30));

  final String label;
  final Duration? every;
  const BackupFrequency(this.label, this.every);
}

/// Where bringing a backup back to this phone is.
enum RestoreStage {
  /// Nothing to restore (or done).
  none,

  /// A backup was unlocked but not restored yet: no backups until it is
  /// restored or skipped, so it isn't replaced by this phone's history.
  offered,

  /// The history is back; media is still coming (carries on by itself).
  media,
}

/// One account's backup settings on this phone.
@immutable
class ChatBackupSettings {
  /// The Google account whose Drive holds the backups (null: not linked).
  final String? email;

  /// Set once a password or key protects the backup.
  final BackupHeader? header;
  final BackupFrequency frequency;
  final bool mobileData;
  final bool includeVideos;

  /// The last good backup (ms), its size and how many messages it holds.
  final int? lastAt;
  final int lastBytes;
  final int lastMessages;

  /// Why the last try failed, in words (cleared by a good backup).
  final String? lastError;

  final RestoreStage restore;

  const ChatBackupSettings({
    this.email,
    this.header,
    this.frequency = BackupFrequency.daily,
    this.mobileData = false,
    this.includeVideos = false,
    this.lastAt,
    this.lastBytes = 0,
    this.lastMessages = 0,
    this.lastError,
    this.restore = RestoreStage.none,
  });

  bool get isLinked => email != null;
  bool get isSetUp => email != null && header != null;

  ChatBackupSettings copyWith({
    String? email,
    bool clearEmail = false,
    BackupHeader? header,
    bool clearHeader = false,
    BackupFrequency? frequency,
    bool? mobileData,
    bool? includeVideos,
    int? lastAt,
    int? lastBytes,
    int? lastMessages,
    String? lastError,
    bool clearError = false,
    RestoreStage? restore,
  }) => ChatBackupSettings(
    email: clearEmail ? null : (email ?? this.email),
    header: clearHeader ? null : (header ?? this.header),
    frequency: frequency ?? this.frequency,
    mobileData: mobileData ?? this.mobileData,
    includeVideos: includeVideos ?? this.includeVideos,
    lastAt: lastAt ?? this.lastAt,
    lastBytes: lastBytes ?? this.lastBytes,
    lastMessages: lastMessages ?? this.lastMessages,
    lastError: clearError ? null : (lastError ?? this.lastError),
    restore: restore ?? this.restore,
  );

  Map<String, dynamic> toJson() => {
    'email': ?email,
    'header': ?header?.toJson(),
    'frequency': frequency.name,
    'mobileData': mobileData,
    'includeVideos': includeVideos,
    'lastAt': ?lastAt,
    'lastBytes': lastBytes,
    'lastMessages': lastMessages,
    'lastError': ?lastError,
    'restore': restore.name,
  };

  factory ChatBackupSettings.fromJson(Map<String, dynamic> j) =>
      ChatBackupSettings(
        email: j['email'] as String?,
        header: j['header'] is Map
            ? BackupHeader.fromJson(Map<String, dynamic>.from(j['header']))
            : null,
        frequency:
            BackupFrequency.values.asNameMap()[j['frequency']] ??
            BackupFrequency.daily,
        mobileData: j['mobileData'] == true,
        includeVideos: j['includeVideos'] == true,
        lastAt: (j['lastAt'] as num?)?.toInt(),
        lastBytes: (j['lastBytes'] as num?)?.toInt() ?? 0,
        lastMessages: (j['lastMessages'] as num?)?.toInt() ?? 0,
        lastError: j['lastError'] as String?,
        restore:
            RestoreStage.values.asNameMap()[j['restore']] ?? RestoreStage.none,
      );
}

/// A backup on Drive made before (another phone, or before reinstalling):
/// its password or key is needed to keep backing up to it.
class ExistingBackup {
  final BackupHeader header;
  final int updatedAt;
  const ExistingBackup(this.header, this.updatedAt);

  bool get usesPassword => header.kdf.isPassword;
}

/// Something the user should hear about, in words.
class ChatBackupError implements Exception {
  final String message;
  const ChatBackupError(this.message);

  @override
  String toString() => message;
}

/// Chat backups to the user's Google Drive, end-to-end encrypted.
///
/// The unlocked data key stays in the phone's secure storage (Keystore /
/// Keychain) so backups run by themselves; the password or 64-digit key is
/// asked only to set up, or to restore on another phone.
class ChatBackup {
  ChatBackup._();
  static final instance = ChatBackup._();

  /// The WorkManager job (Android) that backs up in the background.
  static const taskName = 'chat-backup';

  static const _secure = FlutterSecureStorage();

  String? _uid;

  /// The signed-in account's settings, kept current for the screen.
  final settings = ValueNotifier<ChatBackupSettings>(
    const ChatBackupSettings(),
  );

  /// A backup running now (null otherwise).
  final progress = ValueNotifier<BackupProgress?>(null);

  /// A restore running now (null otherwise): total 0 while the history
  /// comes back, then the media's bytes.
  final restoring = ValueNotifier<BackupProgress?>(null);
  bool _historyRunning = false;
  bool _mediaRunning = false;

  static String _prefsKey(String uid) => 'chat_backup.$uid';
  static String _offerKey(String uid) => 'chat_restore_offered.$uid';
  static String _secretKey(String uid) => 'chat_backup_key.$uid';

  /// Loads [uid]'s settings (signed in), and backs up if one is due.
  Future<void> bind(String uid, {ChatStore? store}) async {
    _uid = uid;
    settings.value = await _load(uid);
    if (store != null) {
      // After the app has settled.
      Timer(const Duration(seconds: 20), () async {
        if (_uid != uid) return;
        // Media still coming from a restore carries on first.
        await _restoreMedia(uid, store, interactive: false);
        if (_uid == uid) await runIfDue(uid, store: store);
      });
    }
  }

  void unbind() {
    _uid = null;
    settings.value = const ChatBackupSettings();
  }

  static Future<ChatBackupSettings> _load(String uid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload(); // another isolate may have written
      final raw = prefs.getString(_prefsKey(uid));
      if (raw == null) return const ChatBackupSettings();
      return ChatBackupSettings.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } catch (_) {
      return const ChatBackupSettings();
    }
  }

  Future<void> _save(String uid, ChatBackupSettings s) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey(uid), jsonEncode(s.toJson()));
    if (_uid == uid) settings.value = s;
  }

  Future<void> _update(
    String uid,
    ChatBackupSettings Function(ChatBackupSettings) change,
  ) async => _save(uid, change(await _load(uid)));

  static Future<List<int>?> _dataKey(String uid) async {
    try {
      final v = await _secure.read(key: _secretKey(uid));
      return v == null ? null : base64Decode(v);
    } catch (_) {
      return null; // unreadable (e.g. restored from another phone)
    }
  }

  // ------------------------------------------------------------ Drive

  /// A Drive access token for [email]. [interactive]: may show Google's
  /// consent screen; otherwise null when that would be needed.
  static Future<String?> _token(
    String email, {
    required bool interactive,
  }) async {
    await googleSignIn();
    final tokens = await GoogleSignInPlatform.instance
        .clientAuthorizationTokensForScopes(
          ClientAuthorizationTokensForScopesParameters(
            request: AuthorizationRequestDetails(
              scopes: const [DriveBackupRemote.scope],
              userId: null,
              email: email,
              promptIfUnauthorized: interactive,
            ),
          ),
        );
    return tokens?.accessToken;
  }

  Future<BackupRemote> _remote(
    String email, {
    required bool interactive,
  }) async {
    final token = await _token(email, interactive: interactive);
    if (token == null) {
      throw const ChatBackupError(
        'Google Drive needs your permission again. Open Chat backup to allow it.',
      );
    }
    return DriveBackupRemote(token);
  }

  /// Picks the Google account for backups and asks for Drive access.
  /// Returns false if the user backed out.
  Future<bool> linkDrive(String uid) async {
    final google = await googleSignIn();
    GoogleSignInAccount account;
    try {
      account = await google.authenticate();
      await account.authorizationClient.authorizeScopes(const [
        DriveBackupRemote.scope,
      ]);
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled ||
          e.code == GoogleSignInExceptionCode.interrupted) {
        return false;
      }
      dev.log(
        'Drive link failed: ${e.code} ${e.description}',
        name: 'ChatBackup',
      );
      throw const ChatBackupError("Couldn't link Google Drive. Try again.");
    }
    await _update(uid, (s) {
      // Another account's Drive: it has its own backup (or none).
      final same = s.email == account.email;
      return s.copyWith(
        email: account.email,
        clearHeader: !same,
        clearError: true,
        restore: same ? null : RestoreStage.none,
      );
    });
    if ((await _load(uid)).header == null) {
      await _secure.delete(key: _secretKey(uid)).catchError((_) {});
    }
    return true;
  }

  /// A backup already on the linked Drive for [uid], or null.
  Future<ExistingBackup?> findExisting(String uid) async {
    final s = await _load(uid);
    final email = s.email;
    if (email == null) throw const ChatBackupError('Link Google Drive first.');
    final remote = await _remote(email, interactive: true);
    try {
      final name = BackupManifest.fileName(uid);
      final file = (await remote.list())
          .where((f) => f.name == name)
          .firstOrNull;
      if (file == null) return null;
      final tmp = File('${(await getTemporaryDirectory()).path}/$name');
      await remote.download(file.id, tmp);
      final m = BackupManifest.fromJson(
        jsonDecode(await tmp.readAsString()) as Map<String, dynamic>,
      );
      await tmp.delete().catchError((_) => tmp);
      return ExistingBackup(m.header, m.updatedAt);
    } finally {
      remote.close();
    }
  }

  /// Protects backups with [secret] (a password, or a recovery key's 64
  /// digits). With [existing], unlocks that backup instead (throws
  /// [BackupKeyError] if [secret] is wrong).
  Future<void> setUp(
    String uid, {
    required String secret,
    required bool isRecoveryKey,
    ExistingBackup? existing,
  }) async {
    final List<int> dataKey;
    final BackupHeader header;
    if (existing != null) {
      dataKey = await existing.header.unwrap(uid, secret);
      header = existing.header;
    } else {
      dataKey = BackupCrypto.newDataKey();
      header = await BackupHeader.create(
        uid: uid,
        dataKey: dataKey,
        secret: secret,
        kdf: isRecoveryKey
            ? BackupKdf.forRecoveryKey()
            : BackupKdf.forPassword(),
      );
    }
    await _secure.write(key: _secretKey(uid), value: base64Encode(dataKey));
    await _update(
      uid,
      (s) => s.copyWith(
        header: header,
        clearError: true,
        // An existing backup isn't replaced until it's restored or skipped.
        restore: existing != null ? RestoreStage.offered : RestoreStage.none,
      ),
    );
    await reschedule(uid);
  }

  // ------------------------------------------------------------ restoring

  /// Whether the Chats tab should offer to restore: backup was never set
  /// up for [uid] on this phone, and the offer wasn't turned down.
  Future<bool> shouldOfferRestore(String uid) async {
    final s = await _load(uid);
    if (s.restore == RestoreStage.offered) return true;
    if (s.isLinked) return false;
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_offerKey(uid)) != true;
  }

  /// Don't offer the restore on the Chats tab again.
  Future<void> dismissRestoreOffer(String uid) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_offerKey(uid), true);
  }

  /// Leaves the unlocked backup's chats where they are: the next backup
  /// replaces them with this phone's.
  Future<void> skipRestore(String uid) async {
    await _update(uid, (s) => s.copyWith(restore: RestoreStage.none));
    await dismissRestoreOffer(uid);
  }

  /// Brings the unlocked backup's chats back to [store]: the history now,
  /// merged with what's here; the media carries on in the background.
  /// Returns how many messages were added. Throws [ChatBackupError].
  Future<int> restore(String uid, {required ChatStore store}) async {
    final s = await _load(uid);
    final email = s.email;
    final dataKey = await _dataKey(uid);
    if (email == null || s.header == null || dataKey == null) {
      throw const ChatBackupError('Unlock your backup first.');
    }
    if (_historyRunning) {
      throw const ChatBackupError('Your chats are already being restored.');
    }
    _historyRunning = true;
    if (_uid == uid) restoring.value = (done: 0, total: 0);
    final temp = Directory(
      '${(await getTemporaryDirectory()).path}/chat_restore_$uid',
    );
    BackupRemote? remote;
    var media = false;
    try {
      remote = await _remote(email, interactive: true);
      final engine = ChatRestoreEngine(
        uid: uid,
        store: store,
        remote: remote,
        dataKey: dataKey,
        temp: temp,
      );
      final (_, index) = await engine.read();
      final added = await engine.restoreHistory(index);
      media = index.media.isNotEmpty;
      await _update(
        uid,
        (s) => s.copyWith(
          restore: media ? RestoreStage.media : RestoreStage.none,
          clearError: true,
        ),
      );
      await dismissRestoreOffer(uid);
      return added.messages;
    } catch (e) {
      dev.log('Restore failed: $e', name: 'ChatBackup');
      if (e is BackupKeyError) {
        // Set up again elsewhere since it was unlocked: unlock it again.
        await _secure.delete(key: _secretKey(uid)).catchError((_) {});
        await _update(
          uid,
          (s) => s.copyWith(clearHeader: true, restore: RestoreStage.none),
        );
      } else if (e is NoBackupFound) {
        await _update(uid, (s) => s.copyWith(restore: RestoreStage.none));
      }
      throw ChatBackupError(_restoreMessage(e));
    } finally {
      remote?.close();
      await temp.delete(recursive: true).catchError((_) => temp);
      _historyRunning = false;
      if (_uid == uid && !media) restoring.value = null;
      if (media) unawaited(_restoreMedia(uid, store, interactive: true));
    }
  }

  static String _restoreMessage(Object e) => switch (e) {
    ChatBackupError() => e.message,
    NoBackupFound() => "There's no chat backup on this Google Drive.",
    BackupKeyError() =>
      'This backup was set up again with another password or key. '
          'Unlock it again to restore.',
    FormatException() => "This backup can't be read.",
    SocketException() ||
    TimeoutException() => 'No connection. Try again when you are online.',
    _ => "Your chats weren't restored. Try again.",
  };

  /// Downloads the backup's media for the restored messages. Carries on
  /// where it stopped; done once every file was tried. Never throws.
  Future<void> _restoreMedia(
    String uid,
    ChatStore store, {
    required bool interactive,
  }) async {
    if (_mediaRunning) return;
    _mediaRunning = true;
    final temp = Directory(
      '${(await getTemporaryDirectory()).path}/chat_restore_media_$uid',
    );
    BackupRemote? remote;
    try {
      final s = await _load(uid);
      final email = s.email;
      final dataKey = await _dataKey(uid);
      if (s.restore != RestoreStage.media || email == null || dataKey == null) {
        return;
      }
      if (!interactive && !await _connectionAllows(s.mobileData)) return;
      remote = await _remote(email, interactive: interactive);
      final engine = ChatRestoreEngine(
        uid: uid,
        store: store,
        remote: remote,
        dataKey: dataKey,
        temp: temp,
      );
      final (_, index) = await engine.read();
      final complete = await engine.restoreMedia(
        index,
        mediaRoot: await ChatMedia.rootFor(uid),
        onFile: (chatId, messageId, file) =>
            ChatMedia.instance.adopt(uid, chatId, messageId, file),
        onProgress: (p) {
          if (_uid == uid) restoring.value = p;
        },
      );
      if (complete) {
        await _update(uid, (s) => s.copyWith(restore: RestoreStage.none));
      }
    } catch (e) {
      dev.log('Media restore paused: $e', name: 'ChatBackup');
      // Nothing left to bring back from.
      if (e is NoBackupFound || e is BackupKeyError) {
        await _update(uid, (s) => s.copyWith(restore: RestoreStage.none));
      }
    } finally {
      remote?.close();
      await temp.delete(recursive: true).catchError((_) => temp);
      _mediaRunning = false;
      if (_uid == uid) restoring.value = null;
    }
  }

  // ------------------------------------------------------------ backing up

  Future<void> setFrequency(String uid, BackupFrequency f) async {
    await _update(uid, (s) => s.copyWith(frequency: f));
    await reschedule(uid);
  }

  Future<void> setMobileData(String uid, bool on) async {
    await _update(uid, (s) => s.copyWith(mobileData: on));
    await reschedule(uid);
  }

  Future<void> setIncludeVideos(String uid, bool on) =>
      _update(uid, (s) => s.copyWith(includeVideos: on));

  /// Keeps the background job (Android) in line with the settings.
  Future<void> reschedule(String uid) async {
    if (!Platform.isAndroid) return;
    final s = await _load(uid);
    try {
      if (!s.isSetUp || s.frequency == BackupFrequency.off) {
        await Workmanager().cancelByUniqueName(taskName);
        return;
      }
      // Checks twice a day; backs up only when one is due.
      await Workmanager().registerPeriodicTask(
        taskName,
        taskName,
        frequency: const Duration(hours: 12),
        initialDelay: const Duration(hours: 1),
        constraints: Constraints(
          networkType: s.mobileData
              ? NetworkType.connected
              : NetworkType.unmetered,
          requiresBatteryNotLow: true,
        ),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
      );
    } catch (e) {
      dev.log('Backup not scheduled: $e', name: 'ChatBackup');
    }
  }

  /// Backs up now (the "Back up now" button). Throws [ChatBackupError].
  Future<void> backUpNow(String uid, {required ChatStore store}) =>
      _run(uid, store: store, interactive: true);

  /// Backs up if one is due and the connection allows it. Never throws.
  Future<void> runIfDue(
    String uid, {
    ChatStore? store,
    bool background = false,
  }) async {
    try {
      final s = await _load(uid);
      final every = s.frequency.every;
      if (!s.isSetUp || every == null) return;
      final last = s.lastAt;
      if (last != null &&
          DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(last)) <
              every - const Duration(hours: 2)) {
        return;
      }
      if (!await _connectionAllows(s.mobileData)) return;
      await _run(uid, store: store, interactive: false);
    } catch (e) {
      dev.log('Scheduled backup skipped: $e', name: 'ChatBackup');
    }
  }

  static Future<bool> _connectionAllows(bool mobileData) async {
    final links = await Connectivity().checkConnectivity();
    if (links.contains(ConnectivityResult.wifi) ||
        links.contains(ConnectivityResult.ethernet)) {
      return true;
    }
    return mobileData && links.contains(ConnectivityResult.mobile);
  }

  Future<void> _run(
    String uid, {
    ChatStore? store,
    required bool interactive,
  }) async {
    final s = await _load(uid);
    final email = s.email;
    final header = s.header;
    if (email == null || header == null) {
      throw const ChatBackupError('Set up chat backup first.');
    }
    // Backing up now would replace chats not restored yet.
    if (s.restore != RestoreStage.none) {
      if (!interactive) return;
      throw ChatBackupError(
        s.restore == RestoreStage.offered
            ? 'Restore or skip the chats in your backup first.'
            : 'Your chat media is still being restored. Back up once it '
                  'is done.',
      );
    }
    final dataKey = await _dataKey(uid);
    if (dataKey == null) {
      await _update(uid, (s) => s.copyWith(clearHeader: true));
      throw const ChatBackupError(
        'Enter your backup password or key again to keep backing up.',
      );
    }
    final lock = await _lock(uid);
    if (lock == null) {
      if (interactive) {
        throw const ChatBackupError('A backup is already running.');
      }
      return;
    }
    final ownStore = store == null ? ChatStore(uid) : null;
    final temp = Directory(
      '${(await getTemporaryDirectory()).path}/chat_backup_$uid',
    );
    BackupRemote? remote;
    if (_uid == uid) progress.value = (done: 0, total: 0);
    try {
      remote = await _remote(email, interactive: interactive);
      final result = await ChatBackupEngine(
        uid: uid,
        store: store ?? ownStore!,
        mediaRoot: await ChatMedia.rootFor(uid),
        remote: remote,
        header: header,
        dataKey: dataKey,
        temp: temp,
        includeVideos: s.includeVideos,
        onProgress: (p) {
          if (_uid == uid) progress.value = p;
        },
      ).run();
      await _update(
        uid,
        (s) => s.copyWith(
          lastAt: DateTime.now().millisecondsSinceEpoch,
          lastBytes: result.bytes,
          lastMessages: result.messages,
          clearError: true,
        ),
      );
    } catch (e) {
      final message = switch (e) {
        ChatBackupError() => e.message,
        BackupKeyChanged() =>
          'Your backup was set up again on another phone. Enter its '
              'password or key to keep backing up.',
        SocketException() ||
        TimeoutException() => 'No connection. The backup will try again later.',
        _ => "The backup didn't finish. It will try again later.",
      };
      dev.log('Backup failed: $e', name: 'ChatBackup');
      if (e is BackupKeyChanged) {
        await _secure.delete(key: _secretKey(uid)).catchError((_) {});
      }
      await _update(
        uid,
        (s) =>
            s.copyWith(lastError: message, clearHeader: e is BackupKeyChanged),
      );
      if (interactive) throw ChatBackupError(message);
    } finally {
      remote?.close();
      await ownStore?.close();
      await temp.delete(recursive: true).catchError((_) => temp);
      await lock.delete().catchError((_) => lock);
      if (_uid == uid) progress.value = null;
    }
  }

  /// One backup at a time, across the app and its background job: a lock
  /// file made only if none is there (or the one there is hours old).
  static Future<File?> _lock(String uid) async {
    final f = File(
      '${(await getApplicationSupportDirectory()).path}/chat_backup_$uid.lock',
    );
    try {
      if (await f.exists() &&
          DateTime.now().difference(await f.lastModified()) >
              const Duration(hours: 3)) {
        await f.delete();
      }
      await f.create(exclusive: true);
      return f;
    } on FileSystemException {
      return null;
    }
  }

  // ------------------------------------------------------------ turning off

  /// Stops backing up on this phone; with [deleteFromDrive], removes the
  /// backup from Drive too.
  Future<void> turnOff(String uid, {required bool deleteFromDrive}) async {
    final s = await _load(uid);
    if (deleteFromDrive && s.email != null) {
      final remote = await _remote(s.email!, interactive: true);
      try {
        for (final f in await remote.list()) {
          if (f.name.startsWith('$uid-') ||
              f.name == BackupManifest.fileName(uid)) {
            await remote.delete(f.id);
          }
        }
      } finally {
        remote.close();
      }
    }
    await forget(uid);
  }

  /// Forgets [uid]'s backup settings and key on this phone (turned off, or
  /// the account was deleted).
  Future<void> forget(String uid) async {
    await _secure.delete(key: _secretKey(uid)).catchError((_) {});
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefsKey(uid));
    if (_uid == uid) settings.value = const ChatBackupSettings();
    if (Platform.isAndroid) {
      await Workmanager().cancelByUniqueName(taskName).catchError((_) {});
    }
  }
}
