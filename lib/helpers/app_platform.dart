import 'package:flutter/foundation.dart';

/// Whether this is the phone app, not a browser or the Windows app.
///
/// Only phones have a push token and send the online dot.
bool get isPhoneApp =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

/// The website has no chat.
bool get hasChat => !kIsWeb;

/// "this phone", or "this PC" in the Windows app.
String get thisDevice => isPhoneApp ? 'this phone' : 'this PC';
