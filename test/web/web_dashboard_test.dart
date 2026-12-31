import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:digital_munshi/permissions/business_access.dart';
import 'package:digital_munshi/permissions/business_role.dart';
import 'package:digital_munshi/permissions/permission.dart';

import 'fakes.dart';

void main() {
  setUpWeb();

  for (final size in [
    const Size(1280, 800),
    const Size(1000, 700),
    const Size(768, 1024),
    const Size(390, 844),
    const Size(320, 640),
  ]) {
    testWidgets('owner sees all figures at $size', (tester) async {
      await openWeb(tester, size: size);
      expect(find.text('PKR 12,500'), findsOneWidget);
      expect(find.text('PKR 2,500'), findsOneWidget); // 4000 - 1500
      expect(find.text('PKR 1,500'), findsOneWidget);
      expect(find.text('PKR 900'), findsOneWidget); // 2 × 450
      expect(find.text('1 low'), findsOneWidget);
      expect(tester.takeException(), isNull); // no overflow
    });
  }

  testWidgets('hides what the role may not see, and does not fetch it', (
    tester,
  ) async {
    final role = BusinessRole(
      id: 'viewer',
      label: 'Viewer',
      pluralLabel: 'Viewers',
      description: '',
      rank: 1,
      permissions: const {Permission.productsView},
    );
    await openWeb(
      tester,
      access: BusinessAccess(userId: 'u2', role: role),
    );
    expect(find.text('PKR 12,500'), findsOneWidget);
    expect(find.text('Low stock now'), findsOneWidget);
    expect(find.textContaining('profit'), findsNothing);
    expect(find.text('PKR 1,500'), findsNothing); // expenses
    expect(find.textContaining('Sales and expenses'), findsNothing);
    expect(find.text('PKR 900'), findsNothing); // stock at cost
    expect(fetched, isNot(contains('expenses')));
  });

  testWidgets('fetches nothing until the role is known', (tester) async {
    await openWeb(tester, access: BusinessAccess.none);
    expect(fetched, ['businesses']);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('a failed load shows an error, not zeros', (tester) async {
    online = false;
    await openWeb(tester);
    expect(find.text("Couldn't load Web test"), findsOneWidget);
    expect(find.textContaining('PKR'), findsNothing);

    online = true;
    await tester.tap(find.text('Try again'));
    await settle(tester);
    expect(find.text('PKR 12,500'), findsOneWidget);
  });

  testWidgets('a failed refresh keeps the figures and says so', (tester) async {
    await openWeb(tester);
    online = false;
    await tester.tap(find.byTooltip('Refresh'));
    await settle(tester);
    expect(find.text('PKR 12,500'), findsOneWidget);
    expect(find.textContaining("Couldn't refresh"), findsOneWidget);
  });

  testWidgets('switches business and opens it next time', (tester) async {
    await openWeb(tester);
    await tester.tap(find.byTooltip('Switch business'));
    await settle(tester);
    await tester.tap(find.text('Second shop'));
    await settle(tester);
    expect(find.text('PKR 700'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), {'web_last_business'}); // nothing else is stored
    expect(prefs.getString('web_last_business'), 'b2');

    await tester.pumpWidget(const SizedBox());
    await openWeb(tester);
    expect(find.text('PKR 700'), findsOneWidget);
  });

  testWidgets('changes the period', (tester) async {
    await openWeb(tester);
    expect(find.text('All time'), findsOneWidget);
    await tester.tap(find.text('All time'));
    await settle(tester);
    await tester.tap(find.text('Today'));
    await settle(tester);
    expect(find.text('PKR 12,500'), findsOneWidget);
    // The day before had nothing.
    await tester.tap(find.byTooltip('Earlier'));
    await settle(tester);
    expect(find.text('Yesterday'), findsOneWidget);
    expect(find.text('0 sales'), findsOneWidget);
  });

  testWidgets('charts can be read as tables', (tester) async {
    await openWeb(tester);
    await tester.tap(find.byTooltip('Show as table').last);
    await settle(tester);
    expect(find.text('PKR 12,500'), findsNWidgets(2)); // card and table
    expect(tester.takeException(), isNull);
  });

  testWidgets('stays fast: nothing is blurred, and it rests', (tester) async {
    await openWeb(tester);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('phones get the menu as a drawer', (tester) async {
    await openWeb(tester, size: const Size(390, 844));
    expect(find.text('Dashboard'), findsNothing);
    await tester.tap(find.byTooltip('Menu'));
    await settle(tester);
    expect(find.text('Dashboard'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
