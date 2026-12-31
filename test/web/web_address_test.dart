import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:digital_munshi/permissions/business_access.dart';
import 'package:digital_munshi/permissions/business_role.dart';
import 'package:digital_munshi/permissions/permission.dart';
import 'package:digital_munshi/web/dashboard/web_period.dart';
import 'package:digital_munshi/web/web_address.dart';
import 'package:digital_munshi/web/web_section.dart';

import 'fakes.dart';

/// Every address put in the address bar; starts with none.
final _shown = <String>[];

Future<void> _open(
  WidgetTester tester,
  String address, {
  Size size = const Size(1280, 800),
  bool appOwner = false,
  BusinessAccess? access,
}) async {
  await openWeb(
    tester,
    address: address,
    size: size,
    appOwner: appOwner,
    access: access,
  );
  // The pages' code is loaded with real async.
  await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
  await settle(tester);
}

void main() {
  setUpWeb();
  setUp(() {
    _shown.clear();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.navigation, (call) async {
      if (call.method == 'routeInformationUpdated') {
        _shown.add((call.arguments as Map)['uri'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.navigation, null),
    );
  });

  test('addresses read back as they were written', () {
    // The website has no chats.
    expect(WebAddress.parse('/chats').section, WebSection.dashboard);
    for (final s in WebSection.values.where((s) => s != WebSection.chats)) {
      final address = WebAddress(
        section: s,
        businessId: 'b-1',
        dates: '2026-12',
        openId: 'x1',
      ).toUri().toString();
      final back = WebAddress.parse(address);
      expect(back.section, s);
      expect(back.toUri().toString(), address);
    }
    expect(const WebAddress().toUri().toString(), '/');
    for (final other in ['', '/', '/nope', '/sales/1', '/index.html', '::']) {
      expect(WebAddress.parse(other).section, WebSection.dashboard);
    }
  });

  test('dates read back; current ones keep up with the calendar', () {
    final today = DateTime(2026, 12, 28);
    for (final (period, text) in [
      (WebPeriod.all, 'all'),
      (WebPeriod.day(today), 'today'),
      (WebPeriod.month(today), 'month'),
      (WebPeriod.year(today), 'year'),
      (WebPeriod.day(DateTime(2026, 12, 5)), '2026-12-05'),
      (WebPeriod.month(DateTime(2026, 3)), '2026-03'),
      (WebPeriod.year(DateTime(2025)), '2025'),
      (
        WebPeriod.custom(DateTime(2026, 1, 2), DateTime(2026, 2, 3)),
        '2026-01-02_2026-02-03',
      ),
    ]) {
      expect(period.toAddress(today), text);
      expect(WebPeriod.fromAddress(text, today), period);
    }
    expect(
      WebPeriod.fromAddress('today', DateTime(2026, 12, 29)),
      WebPeriod.day(DateTime(2026, 12, 29)),
    );
    for (final bad in ['', 'x', '2026-02-03_2026-01-02', '1_2_3']) {
      expect(WebPeriod.fromAddress(bad, today), isNull);
    }
  });

  testWidgets('starting leaves the address alone', (tester) async {
    await _open(tester, '/sales?business=b1&dates=all');
    expect(_shown, isEmpty);
    expect(find.text('Record sale'), findsOneWidget);
    expect(find.text('All time'), findsOneWidget);
  });

  testWidgets('each page has its address', (tester) async {
    await _open(tester, '/');
    for (final (page, address) in [
      ('Products', '/products?business=b1'),
      ('Ledger', '/ledger'),
      ('Dashboard', '/?business=b1'),
    ]) {
      await tester.tap(find.widgetWithText(ListTile, page));
      await settle(tester);
      expect(_shown.last, address);
    }
  });

  testWidgets('opens the business of the address', (tester) async {
    await _open(tester, '/products?business=b2');
    await tester.tap(find.widgetWithText(ListTile, 'Sales'));
    await settle(tester);
    expect(_shown.last, '/sales?business=b2');
  });

  for (final size in [const Size(1280, 800), const Size(390, 844)]) {
    testWidgets('reopens an event at $size', (tester) async {
      await _open(tester, '/events?open=ev1', size: size);
      expect(find.byTooltip('Members & balances'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('reopens a project at $size, until closed', (tester) async {
      await _open(tester, '/projects?open=pr1', size: size, appOwner: true);
      expect(find.byTooltip('Download or share PDF'), findsOneWidget);
      expect(_shown.where((a) => a != '/projects?open=pr1'), isEmpty);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(find.byTooltip('Download or share PDF'), findsNothing);
      expect(_shown.last, '/projects');
    });
  }

  testWidgets("an address doesn't open what the role may not", (tester) async {
    final role = BusinessRole(
      id: 'seller',
      label: 'Seller',
      pluralLabel: 'Sellers',
      description: '',
      rank: 1,
      permissions: const {Permission.salesCreate},
    );
    final access = BusinessAccess(userId: 'u2', role: role);
    await _open(tester, '/expenses?business=b1', access: access);
    expect(find.text('Add expense'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await _open(tester, '/projects', access: access);
    expect(find.text('Add project'), findsNothing);
  });
}
