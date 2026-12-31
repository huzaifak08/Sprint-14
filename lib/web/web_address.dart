import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:digital_munshi/web/desktop_extras.dart';
import 'package:digital_munshi/web/web_section.dart';

/// What the browser's address says is open, e.g.
/// `/sales?business=…&dates=2026-12`. Reloading the page opens it again.
///
/// Holds no names, amounts or search text: browsers keep a history of
/// addresses.
@immutable
class WebAddress {
  final WebSection section;
  final String? businessId;

  /// See `WebPeriod.toAddress`; null for the usual dates.
  final String? dates;

  /// The open event or project.
  final String? openId;

  const WebAddress({
    this.section = WebSection.dashboard,
    this.businessId,
    this.dates,
    this.openId,
  });

  /// An address that isn't one of the app's opens the dashboard.
  factory WebAddress.parse(String address) {
    final uri = Uri.tryParse(address);
    final path = uri?.pathSegments.where((s) => s.isNotEmpty).toList();
    final section = path == null || path.length != 1
        ? null
        : WebSection.values.asNameMap()[path.single];
    if (uri == null ||
        (section == null && path!.isNotEmpty) ||
        (section == WebSection.chats && DesktopExtras.app == null)) {
      return const WebAddress();
    }
    final query = uri.queryParameters;
    return WebAddress(
      section: section ?? WebSection.dashboard,
      businessId: query['business'],
      dates: query['dates'],
      openId: query['open'],
    );
  }

  Uri toUri() {
    final query = {'business': ?businessId, 'dates': ?dates, 'open': ?openId};
    return Uri(
      path: section == WebSection.dashboard ? '/' : '/${section.name}',
      queryParameters: query.isEmpty ? null : query,
    );
  }

  /// Puts it in the browser's address bar, without reloading anything.
  void show() =>
      SystemNavigator.routeInformationUpdated(uri: toUri(), replace: true);
}
