/// Outside a browser (the Windows app, tests) there is no page to reload.
void reloadPage() {}

void warnBeforeLeavingPage(bool warn) {}

/// The last file "downloaded", for tests.
({String name, String text})? lastDownload;

/// The last address opened, for tests.
String? lastOpened;

void openInNewTab(String url) => lastOpened = url;

/// Set by the Windows app: asks where to save the file, and saves it.
void Function(String name, String text)? saveTextFile;

void downloadText(String name, String text) {
  lastDownload = (name: name, text: text);
  saveTextFile?.call(name, text);
}
