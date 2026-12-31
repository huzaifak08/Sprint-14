import 'dart:async';
import 'dart:developer' as dev;

import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi_windows/updates/updates.dart';

/// The version from the Microsoft Store. Windows itself looks, downloads and
/// installs (windows/runner/store_updates.cpp).
class StoreUpdates extends Updates {
  static const _runner = MethodChannel('digital_munshi/store');

  final Future<bool> Function(Uri page) _open;

  StoreUpdates({super.current, Future<bool> Function(Uri page)? open})
    : _open = open ?? launchUrl;

  @override
  bool available = false;

  @override
  String get offer =>
      'The Microsoft Store has a newer version. '
      '$appName closes, updates and opens again. Everything you saved stays.';

  @override
  Future<UpdateCheck> look() async {
    try {
      available = await _runner.invokeMethod<bool>('look') ?? false;
      return available ? UpdateCheck.found : UpdateCheck.upToDate;
    } on PlatformException catch (e) {
      dev.log('No update: ${e.message}', name: 'Updates'); // offline, maybe
      return UpdateCheck.failed;
    }
  }

  @override
  Future<void> install() async {
    if (!available || installing) return;
    installing = true;
    problem = null;
    percent = 0;
    changed();
    _runner.setMethodCallHandler((call) async {
      if (call.method == 'progress') progress(call.arguments as int);
    });
    var end = '';
    try {
      end = await _runner.invokeMethod<String>('install') ?? '';
    } on PlatformException catch (e) {
      dev.log('Update failed: ${e.message}', name: 'Updates');
    }
    _runner.setMethodCallHandler(null);
    if (!installing) return; // changed their mind here
    installing = false;
    // Normally Windows has closed the app by now.
    problem = switch (end) {
      'done' => 'It is installed. Close $appName and open it again.',
      'cancelled' => null, // changed their mind in Windows' own window
      _ => await _openStore(),
    };
    changed();
  }

  Future<String> _openStore() async {
    try {
      if (await _open(Uri.parse('ms-windows-store://downloadsandupdates'))) {
        return 'The Microsoft Store opens. Update $appName there.';
      }
    } on PlatformException catch (e) {
      dev.log('No Store: ${e.message}', name: 'Updates');
    }
    return "Couldn't update. Open the Microsoft Store and update $appName "
        'there.';
  }

  @override
  void cancel() {
    if (installing) {
      unawaited(_runner.invokeMethod<void>('cancel').catchError((_) {}));
    }
    super.cancel();
  }
}
