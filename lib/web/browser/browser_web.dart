import 'dart:js_interop';

@JS('window.location.reload')
external void _reload();

@JS('window.addEventListener')
external void _addListener(String type, JSFunction listener);

@JS('window.removeEventListener')
external void _removeListener(String type, JSFunction listener);

extension type _Event(JSObject _) implements JSObject {
  external void preventDefault();
}

final JSFunction _ask = ((_Event event) => event.preventDefault()).toJS;

/// Reloads the page, which empties everything the app keeps in memory.
void reloadPage() {
  warnBeforeLeavingPage(false);
  _reload();
}

/// While on, the browser asks before closing or reloading the page.
void warnBeforeLeavingPage(bool warn) {
  _removeListener('beforeunload', _ask);
  if (warn) _addListener('beforeunload', _ask);
}

@JS('Blob')
extension type _Blob._(JSObject _) implements JSObject {
  external factory _Blob(JSArray<JSString> parts, _BlobOptions options);
}

extension type _BlobOptions._(JSObject _) implements JSObject {
  external factory _BlobOptions({String type});
}

@JS('URL.createObjectURL')
external String _createUrl(_Blob blob);

@JS('URL.revokeObjectURL')
external void _revokeUrl(String url);

extension type _Link._(JSObject _) implements JSObject {
  external set href(String value);
  external set download(String value);
  external set target(String value);
  external set rel(String value);
  external void click();
}

@JS('document.createElement')
external _Link _createElement(String tag);

void openInNewTab(String url) {
  _createElement('a')
    ..href = url
    ..target = '_blank'
    ..rel = 'noopener'
    ..click();
}

/// Has the browser download [text] as a file.
void downloadText(String name, String text) {
  final blob = _Blob(
    [text.toJS].toJS,
    _BlobOptions(type: 'text/csv;charset=utf-8'),
  );
  final url = _createUrl(blob);
  _createElement('a')
    ..href = url
    ..download = name
    ..click();
  Future.delayed(const Duration(minutes: 1), () => _revokeUrl(url));
}
