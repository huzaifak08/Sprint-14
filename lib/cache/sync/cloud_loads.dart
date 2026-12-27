import 'package:flutter/foundation.dart';

/// How the last download of some data went.
@immutable
class CloudLoad {
  /// When it last succeeded; null until then.
  final DateTime? loadedAt;

  /// When the latest try failed (or the device was offline); null when it
  /// succeeded.
  final DateTime? failedAt;
  const CloudLoad({this.loadedAt, this.failedAt});

  bool get failed => failedAt != null;

  /// Whether a try has finished, either way, since [moment].
  bool finishedSince(DateTime moment) =>
      !(failedAt ?? loadedAt ?? DateTime(0)).isBefore(moment);
}

/// Records whether each background download from the cloud finished.
///
/// The providers show the local cache first and only log a failed download.
/// That suits phones, where the cache has the last known data. On web the
/// cache starts empty, so screens need this to tell "nothing there" from
/// "not loaded yet" and "couldn't load".
class CloudLoads {
  CloudLoads._();

  static final ValueNotifier<Map<String, CloudLoad>> all = ValueNotifier(
    const {},
  );

  static const user = 'user';
  static const businesses = 'businesses';
  static const ledger = 'ledger';
  static const events = 'events';
  static const projects = 'projects';
  static String products(String businessId) => 'products_$businessId';
  static String sales(String businessId) => 'sales_$businessId';
  static String expenses(String businessId) => 'expenses_$businessId';

  static void done(String key) =>
      all.value = {...all.value, key: CloudLoad(loadedAt: DateTime.now())};

  static void failed(String key) => all.value = {
    ...all.value,
    key: CloudLoad(
      loadedAt: all.value[key]?.loadedAt,
      failedAt: DateTime.now(),
    ),
  };

  static void clear() => all.value = const {};
}
