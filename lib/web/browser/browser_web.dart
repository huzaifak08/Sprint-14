import 'dart:js_interop';

@JS('window.location.reload')
external void _reload();

/// Reloads the page, which empties everything the app keeps in memory.
void reloadPage() => _reload();
