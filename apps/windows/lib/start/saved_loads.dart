import 'dart:convert';

import 'package:digital_munshi/cache/sync/cloud_loads.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Remembers, across restarts, what has been downloaded and when.
///
/// The website's pages show figures only once [CloudLoads] says they were
/// downloaded. There the cache is empty after a restart; here it isn't, so
/// without internet the pages show what's on this PC, and from when it is.
class SavedLoads {
  SavedLoads._();

  static const _key = 'windows-cloud-loads';

  /// Brings back what was remembered if it is [user]'s, and keeps it up to
  /// date from then on.
  static Future<void> start({required String? user}) async {
    final prefs = await SharedPreferences.getInstance();
    final loads = _read(prefs.getString(_key), user);
    CloudLoads.all.value = loads;
    owner = user;
    CloudLoads.all
      ..removeListener(_save)
      ..addListener(_save);
    _save();
  }

  /// Whose downloads they are; null while signed out.
  static String? owner;

  static Map<String, CloudLoad> _read(String? saved, String? user) {
    if (saved == null || user == null) return const {};
    try {
      final data = jsonDecode(saved) as Map<String, dynamic>;
      if (data['user'] != user) return const {};
      return {
        for (final e in (data['loads'] as Map<String, dynamic>).entries)
          e.key: CloudLoad(loadedAt: DateTime.parse(e.value as String)),
      };
    } catch (_) {
      return const {}; // everything is simply downloaded again
    }
  }

  static Future<void> _save() async {
    final loads = {
      for (final e in CloudLoads.all.value.entries)
        if (e.value.loadedAt case final at?) e.key: at.toIso8601String(),
    };
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode({'user': owner, 'loads': loads}));
  }
}
