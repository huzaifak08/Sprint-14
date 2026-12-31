import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:digital_munshi_windows/start/store_copy.dart';
import 'package:digital_munshi_windows/updates/installer_updates.dart';
import 'package:digital_munshi_windows/updates/store_updates.dart';

enum UpdateCheck { found, upToDate, failed }

/// Looks for a newer version of the app and installs it, but only when the
/// person says so. Where it comes from depends on how the app was installed:
/// [InstallerUpdates] or [StoreUpdates].
abstract class Updates extends ChangeNotifier {
  /// Set by the workflow. Without it, as while developing, there is nothing
  /// to look for.
  static const _version = String.fromEnvironment('APP_VERSION');

  final String current;

  Updates({this.current = _version});

  factory Updates.ofThisCopy() =>
      isStoreCopy ? StoreUpdates() : InstallerUpdates();

  Future<UpdateCheck>? _checking;
  Timer? _timer;
  bool _disposed = false;

  /// Whether there is a newer version.
  bool get available;

  /// The question to ask then.
  String get offer;

  /// Whether to bring it up without being asked: once, after the app opened.
  bool shouldAsk = false;

  bool installing = false;

  /// How the last try ended, if the app is still open after it.
  String? problem;

  /// How much of the new version is downloaded.
  int percent = 0;

  bool get possible => current.isNotEmpty;

  /// Looks now, and every few hours while the app stays open. Only the first
  /// look asks; a later one could interrupt someone filling in a form.
  void start() {
    if (!possible) return;
    unawaited(check(ask: true));
    _timer = Timer.periodic(const Duration(hours: 6), (_) => check());
  }

  Future<UpdateCheck> check({bool ask = false}) =>
      _checking ??= _look(ask).whenComplete(() => _checking = null);

  Future<UpdateCheck> _look(bool ask) async {
    if (installing) return UpdateCheck.found;
    final result = await look();
    if (result == UpdateCheck.found) {
      shouldAsk = ask;
      changed();
    }
    return result;
  }

  /// Looks once. After [UpdateCheck.found], [available] is true.
  @protected
  Future<UpdateCheck> look();

  /// Downloads the new version, which then closes the app, replaces it and
  /// opens it again.
  Future<void> install();

  /// The app won't close any more.
  @mustCallSuper
  void cancel() {
    installing = false;
    problem = null;
    changed();
  }

  @protected
  void progress(int now) {
    if (now == percent) return;
    percent = now;
    changed();
  }

  @protected
  void changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
