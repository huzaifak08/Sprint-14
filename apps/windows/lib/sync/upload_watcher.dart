import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:digital_munshi/cache/init_cache.dart';
import 'package:digital_munshi/cache/sync/sync_utils.dart';

@immutable
class UploadStatus {
  final bool online;

  /// Something entered on this PC isn't in the cloud yet.
  final bool waiting;
  const UploadStatus({required this.online, required this.waiting});

  @override
  bool operator ==(Object other) =>
      other is UploadStatus &&
      other.online == online &&
      other.waiting == waiting;

  @override
  int get hashCode => Object.hash(online, waiting);
}

/// Keeps an eye on what still has to reach the cloud, and sends it once
/// there is a connection.
///
/// The app's providers save on the device first and upload right after. This
/// covers what couldn't be uploaded then, also from before a restart.
class UploadWatcher extends ValueNotifier<UploadStatus> {
  final Future<bool> Function() _isOnline;
  final Future<bool> Function() _hasWaiting;
  final Future<void> Function() _upload;
  final Duration retryEvery;

  late final Timer _timer;
  late final StreamSubscription<Object?> _connection;
  bool _checking = false;
  bool _uploading = false;
  bool _disposed = false;

  /// Runs while it's too soon to try again.
  Timer? _pause;

  UploadWatcher({
    required Future<void> Function() upload,
    Future<bool> Function() isOnline = isOnline,
    Future<bool> Function() hasWaiting = LocalCacheManager.hasUnsyncedData,
    Stream<Object?>? connectionChanges,
    Duration checkEvery = const Duration(seconds: 2),
    this.retryEvery = const Duration(seconds: 20),
  }) : _upload = upload,
       _isOnline = isOnline,
       _hasWaiting = hasWaiting,
       super(const UploadStatus(online: true, waiting: false)) {
    _timer = Timer.periodic(checkEvery, (_) => check());
    _connection = (connectionChanges ?? Connectivity().onConnectivityChanged)
        .listen((_) {
          _pause?.cancel(); // don't wait for the next retry
          check();
        });
    check();
  }

  Future<void> check() async {
    if (_checking) return;
    _checking = true;
    try {
      final status = UploadStatus(
        online: await _isOnline(),
        waiting: await _hasWaiting(),
      );
      if (_disposed) return;
      value = status;
      if (status.online && status.waiting) unawaited(_tryUpload());
    } finally {
      _checking = false;
    }
  }

  Future<void> _tryUpload() async {
    if (_uploading || (_pause?.isActive ?? false)) return;
    _uploading = true;
    _pause = Timer(retryEvery, () {});
    try {
      await _upload().timeout(const Duration(minutes: 1));
    } catch (_) {
      // Still on this PC: the next try follows.
    } finally {
      _uploading = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer.cancel();
    _pause?.cancel();
    _connection.cancel();
    super.dispose();
  }
}
