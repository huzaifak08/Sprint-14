/// Outside a browser (tests) there is no page to reload.
void reloadPage() {}

void warnBeforeLeavingPage(bool warn) {}

/// The last file "downloaded", for tests.
({String name, String text})? lastDownload;

void downloadText(String name, String text) =>
    lastDownload = (name: name, text: text);
