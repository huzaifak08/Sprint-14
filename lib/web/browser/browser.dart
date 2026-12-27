/// The few things that need the browser itself.
library;

export 'browser_stub.dart' if (dart.library.js_interop) 'browser_web.dart';
