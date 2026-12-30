import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:digital_munshi/cache/init_cache.dart';
import 'package:digital_munshi/cache/sync/pending_sync.dart';
import 'package:digital_munshi/cache/tables/user_table.dart';
import 'package:digital_munshi/providers/current_user_provider/current_user_provider.dart';
import 'package:digital_munshi/web/browser/browser.dart';
import 'package:digital_munshi/web/storage/memory_database.dart';

enum SaveStatus {
  /// Everything entered is in the cloud.
  saved,

  /// On its way there.
  saving,

  /// Not there after a while. Kept in memory and tried again.
  notSaved,
}

/// Whether what was entered on this page has reached the cloud.
///
/// The providers save to the cache first and upload afterwards, only logging
/// a failure. On a phone the cache keeps such changes; on web it's gone with
/// the page. So this watches the cache for rows that aren't uploaded, tries
/// them again, and has the browser warn before the page is closed.
///
/// The Windows app keeps them as the phone does ([keepsUnsaved]).
class WebSaveState extends ValueNotifier<SaveStatus> {
  final Listenable _changes;
  final Future<bool> Function() _hasPending;
  final Future<void> Function() _upload;
  final void Function(bool warn) _warnBeforeLeaving;

  /// What isn't uploaded is still there after closing the app.
  final bool keepsUnsaved;

  /// After this long unsaved, it's called [SaveStatus.notSaved].
  final Duration patience;
  final Duration retryEvery;

  Timer? _patienceTimer;
  Timer? _retryTimer;
  bool _checking = false;
  bool _checkAgain = false;
  bool _uploading = false;
  bool _disposed = false;

  WebSaveState({
    required Listenable changes,
    required Future<bool> Function() hasPending,
    required Future<void> Function() upload,
    void Function(bool warn) warnBeforeLeaving = warnBeforeLeavingPage,
    this.keepsUnsaved = false,
    this.patience = const Duration(seconds: 12),
    this.retryEvery = const Duration(seconds: 20),
  }) : _changes = changes,
       _hasPending = hasPending,
       _upload = upload,
       _warnBeforeLeaving = warnBeforeLeaving,
       super(SaveStatus.saved) {
    _changes.addListener(_check);
  }

  /// Runs after every cache write, so it only reads once per burst.
  Future<void> _check() async {
    if (_checking) {
      _checkAgain = true;
      return;
    }
    _checking = true;
    try {
      do {
        _checkAgain = false;
        final pending = await _hasPending();
        if (_disposed) return;
        pending ? _waiting() : _done();
      } while (_checkAgain);
    } finally {
      _checking = false;
    }
  }

  void _waiting() {
    if (value != SaveStatus.saved) return;
    value = SaveStatus.saving;
    _warnBeforeLeaving(true);
    _startPatience();
    _retryTimer = Timer.periodic(retryEvery, (_) => _tryUpload());
  }

  void _startPatience() {
    _patienceTimer?.cancel();
    _patienceTimer = Timer(patience, () => value = SaveStatus.notSaved);
  }

  void _done() {
    if (value == SaveStatus.saved) return;
    _patienceTimer?.cancel();
    _retryTimer?.cancel();
    _warnBeforeLeaving(false);
    value = SaveStatus.saved;
  }

  Future<void> _tryUpload() async {
    if (_uploading) return;
    _uploading = true;
    try {
      // While offline, Firestore's writes only finish once it's back.
      await _upload().timeout(const Duration(minutes: 1));
    } catch (_) {
      // Still pending: the next try follows.
    } finally {
      _uploading = false;
    }
  }

  /// Tries again now.
  void retry() {
    if (value == SaveStatus.saved) return;
    value = SaveStatus.saving;
    _startPatience();
    _tryUpload();
  }

  /// Waits until everything is saved; false when it isn't within [limit].
  Future<bool> flush([Duration limit = const Duration(seconds: 8)]) async {
    await _check();
    if (value == SaveStatus.saved) return true;
    final saved = Completer<bool>();
    void listen() {
      if (value == SaveStatus.saved && !saved.isCompleted) saved.complete(true);
    }

    addListener(listen);
    _tryUpload();
    try {
      return await saved.future.timeout(limit, onTimeout: () => false);
    } finally {
      removeListener(listen);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _changes.removeListener(_check);
    _patienceTimer?.cancel();
    _retryTimer?.cancel();
    super.dispose();
  }
}

final webSaveStateProvider = Provider<WebSaveState>((ref) {
  final db = LocalCacheManager.database;
  final file = db is MemoryDatabase || db == null ? null : _FileChanges();
  final state = WebSaveState(
    changes: file ?? (db is MemoryDatabase ? db.changes : ValueNotifier(0)),
    keepsUnsaved: file != null,
    // The profile isn't among the tables the first one looks at.
    hasPending: () async =>
        await LocalCacheManager.hasUnsyncedData() ||
        (await LocalCacheManager.queryAllRows(
          UserTable.tableName,
          where: 'isSynced = ?',
          whereArgs: [0],
        )).isNotEmpty,
    upload: () => Future.wait([
      syncAllPending(ref.read),
      ref.read(currentUserProvider.notifier).syncPendingData(),
    ]),
  );
  final connection = file == null
      ? null
      : Connectivity().onConnectivityChanged.listen((_) => state.retry());
  ref.onDispose(() {
    connection?.cancel();
    state.dispose();
    file?.dispose();
  });
  return state;
});

/// The Windows app's cache is an SQLite file, which doesn't tell when it
/// changes: it's looked at every two seconds.
class _FileChanges extends ChangeNotifier {
  late final Timer _timer = Timer.periodic(
    const Duration(seconds: 2),
    (_) => notifyListeners(),
  );

  _FileChanges() {
    _timer; // starts it
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }
}
