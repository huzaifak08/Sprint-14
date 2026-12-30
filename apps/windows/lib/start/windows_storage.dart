import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Lets the phone app's cache work on Windows as it is: the same SQLite
/// tables, in the app's own folder of the Windows user. False when there is
/// no cache there yet.
Future<bool> useWindowsStorage() async {
  sqfliteFfiInit();
  final folder = await getApplicationSupportDirectory();
  await databaseFactoryFfi.setDatabasesPath(folder.path);
  sqflite.databaseFactory = databaseFactoryFfi;
  return databaseFactoryFfi.databaseExists(p.join(folder.path, _cacheFile));
}

/// As in the phone app's `LocalCacheManager`.
const _cacheFile = 'digital_munshi.db';
