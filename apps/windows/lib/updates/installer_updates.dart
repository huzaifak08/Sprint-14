import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi_windows/updates/updates.dart';

/// The version that the installer put here.
///
/// `.github/workflows/windows.yml` puts new versions in the GitHub release
/// named "windows": `update.json` with the newest version and its checksum,
/// and the installers.
class InstallerUpdates extends Updates {
  static const _releases = String.fromEnvironment(
    'UPDATES_FROM',
    defaultValue:
        'https://github.com/huzaifak08/Sprint-14/releases/download/windows',
  );

  final String releases;
  final Future<void> Function(String program, List<String> arguments) _start;
  final void Function() _quit;

  InstallerUpdates({
    super.current,
    this.releases = _releases,
    Future<void> Function(String program, List<String> arguments) start =
        _startProgram,
    void Function() quit = _quitApp,
  }) : _start = start,
       _quit = quit;

  static Future<void> _startProgram(String program, List<String> arguments) =>
      Process.start(program, arguments, mode: ProcessStartMode.detached);

  static void _quitApp() => exit(0);

  String _hash = '';

  /// The newest version, if it's newer than this one.
  String? newest;

  @override
  bool get available => newest != null;

  @override
  String get offer =>
      'Update from $current to $newest? '
      '$appName downloads it, closes, updates and opens again. '
      'Everything you saved stays.';

  @override
  Future<UpdateCheck> look() async {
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
        return UpdateCheck.found;
      }
      return UpdateCheck.upToDate;
    } on Exception catch (e) {
      dev.log('No update: $e', name: 'Updates'); // offline, for example
      return UpdateCheck.failed;
    }
  }

  @override
  Future<void> install() async {
    if (newest == null || installing) return;
    installing = true;
    problem = null;
    percent = 0;
    changed();
    try {
      final setup = await _download();
      if (!installing) return; // changed their mind
      await _start(setup.path, ['/SILENT', '/NORESTART']);
      _quit();
    } on Exception catch (e) {
      dev.log('Update failed: $e', name: 'Updates');
      if (!installing) return;
      installing = false;
      problem = "Couldn't download it. Check your internet and try again.";
      changed();
    }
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
        progress(bytes.length * 100 ~/ size);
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
