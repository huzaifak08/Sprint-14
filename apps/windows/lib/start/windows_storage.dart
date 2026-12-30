import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Lets the phone app's cache work on Windows as it is: the same SQLite
/// tables, in the app's own folder of the Windows user.
Future<void> useWindowsStorage() async {
  sqfliteFfiInit();
  final folder = await getApplicationSupportDirectory();
  await databaseFactoryFfi.setDatabasesPath(folder.path);
  sqflite.databaseFactory = databaseFactoryFfi;
}
