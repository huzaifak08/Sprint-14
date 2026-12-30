import 'package:flutter/foundation.dart';

/// Whether this is the phone app, not a browser or the Windows app.
///
/// Only phones have a push token, show reminders and send the online dot.
bool get isPhoneApp =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

/// Whether a project's closed testing releases are shown: on the phone and the
/// website, not in the Windows app.
bool get showsReleases => kIsWeb || isPhoneApp;
