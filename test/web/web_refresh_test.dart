import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

/// The top bar's refresh button turns while something is downloading.
void main() {
  setUpWeb();

  Future<void> goTo(WidgetTester tester, String page) async {
    await tester.tap(find.text(page).first);
    await settle(tester);
  }

  Future<void> refresh(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Refresh'));
    await settle(tester);
  }

  final turning = find.byType(CircularProgressIndicator);

  testWidgets('stops on every page, whichever was refreshed', (tester) async {
    await openWeb(tester);
    await goTo(tester, 'Ledger');
    await goTo(tester, 'Dashboard');
    await refresh(tester);
    for (final page in ['Ledger', 'Profile', 'Events', 'Sales', 'Dashboard']) {
      await goTo(tester, page);
      expect(turning, findsNothing, reason: page);
    }
    await goTo(tester, 'Ledger');
    await refresh(tester);
    for (final page in ['Dashboard', 'Products', 'Expenses', 'Profile']) {
      await goTo(tester, page);
      expect(turning, findsNothing, reason: page);
    }
  });

  testWidgets('stops after reloading the browser on any page', (tester) async {
    for (final address in ['/', '/ledger', '/events', '/profile']) {
      await tester.pumpWidget(const SizedBox());
      await openWeb(tester, address: address);
      expect(turning, findsNothing, reason: address);
    }
  });

  testWidgets('gives up when no answer comes', (tester) async {
    await openWeb(tester);
    hanging = true;
    await refresh(tester);
    expect(turning, findsOneWidget);
    await tester.pump(const Duration(seconds: 46));
    await settle(tester);
    expect(turning, findsNothing);
    expect(find.text('PKR 12,500'), findsOneWidget);
    expect(find.textContaining("Couldn't refresh"), findsOneWidget);
  });
}
