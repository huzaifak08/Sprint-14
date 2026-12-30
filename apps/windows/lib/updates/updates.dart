import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

enum UpdateCheck { found, upToDate, failed }

/// Looks for a newer version of the app and installs it, but only when the
/// person says so.
///
/// `.github/workflows/windows.yml` puts new versions in the GitHub release
/// named "windows": `update.json` with the newest version and its checksum,
/// and the installers.
class Updates extends ChangeNotifier {
  /// Set by the workflow. Without it, as while developing, there is nothing
  /// to look for.
  static const _version = String.fromEnvironment('APP_VERSION');
  static const _releases = String.fromEnvironment(
    'UPDATES_FROM',
    defaultValue:
        'https://github.com/huzaifak08/Sprint-14/releases/download/windows',
  );

  final String current;
  final String releases;
  final Future<void> Function(String program, List<String> arguments) _start;
  final void Function() _quit;

  Updates({
    this.current = _version,
    this.releases = _releases,
    Future<void> Function(String program, List<String> arguments) start =
        _startProgram,
    void Function() quit = _quitApp,
  }) : _start = start,
       _quit = quit;

  static Future<void> _startProgram(String program, List<String> arguments) =>
      Process.start(program, arguments, mode: ProcessStartMode.detached);

  static void _quitApp() => exit(0);

  Future<UpdateCheck>? _checking;
  Timer? _timer;
  String _hash = '';
  bool _disposed = false;

  /// The newest version, if it's newer than this one.
  String? newest;

  /// Whether to bring it up without being asked: once, after the app opened.
  bool shouldAsk = false;

  bool installing = false;
  bool failed = false;

  /// How much of the installer is downloaded.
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
    try {
      final response = await http
          .get(Uri.parse('$releases/update.json'))
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) return UpdateCheck.failed;
      if (jsonDecode(response.body) case {
        'version': final String version,
        'sha256': final String hash,
      } when isNewer(version, current)) {
        newest = version;
        _hash = hash;
        shouldAsk = ask;
        _changed();
        return UpdateCheck.found;
      }
      return UpdateCheck.upToDate;
    } on Exception catch (e) {
      dev.log('No update: $e', name: 'Updates'); // offline, for example
      return UpdateCheck.failed;
    }
  }

  /// Downloads the new version, closes the app and lets the installer replace
  /// and reopen it.
  Future<void> install() async {
    if (newest == null || installing) return;
    installing = true;
    failed = false;
    percent = 0;
    _changed();
    try {
      final setup = await _download();
      if (!installing) return; // changed their mind
      await _start(setup.path, ['/SILENT', '/NORESTART']);
      _quit();
    } on Exception catch (e) {
      dev.log('Update failed: $e', name: 'Updates');
      if (!installing) return;
      installing = false;
      failed = true;
      _changed();
    }
  }

  /// The app won't close any more.
  void cancel() {
    installing = false;
    failed = false;
    _changed();
  }

  Future<File> _download() async {
    final client = http.Client();
    try {
      final address = Uri.parse('$releases/digital-munshi-setup-$newest.exe');
      final response = await client
          .send(http.Request('GET', address))
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        throw HttpException('Status ${response.statusCode}', uri: address);
      }
      final bytes = BytesBuilder(copy: false);
      // Gives up when nothing arrives any more, but not on slow internet.
      await for (final part in response.stream.timeout(
        const Duration(seconds: 60),
      )) {
        if (!installing) throw const HttpException('Cancelled');
        bytes.add(part);
        final size = response.contentLength ?? bytes.length;
        final now = bytes.length * 100 ~/ size;
        if (now == percent) continue;
        percent = now;
        _changed();
      }
      final setup = bytes.takeBytes();
      if ('${sha256.convert(setup)}' != _hash) {
        throw const HttpException('The download is damaged');
      }
      final folder = await Directory(
        '${Directory.systemTemp.path}/digital-munshi-update',
      ).create();
      return await File(
        '${folder.path}/digital-munshi-setup.exe',
      ).writeAsBytes(setup, flush: true);
    } finally {
      client.close();
    }
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}

/// Compares versions like 0.1.42. Anything else is never newer.
bool isNewer(String candidate, String current) {
  List<int>? numbers(String text) =>
      RegExp(r'^\d{1,6}\.\d{1,6}\.\d{1,6}$').hasMatch(text)
      ? text.split('.').map(int.parse).toList()
      : null;
  final a = numbers(candidate), b = numbers(current);
  if (a == null || b == null) return false;
  for (var i = 0; i < 3; i++) {
    if (a[i] != b[i]) return a[i] > b[i];
  }
  return false;
}
