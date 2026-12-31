import 'dart:io';

import 'package:path/path.dart' as p;

/// Whether this copy came from the Microsoft Store, not from our installer.
/// Only the Store's package has this file next to the app.
final bool isStoreCopy = File(
  p.join(p.dirname(Platform.resolvedExecutable), 'AppxManifest.xml'),
).existsSync();
