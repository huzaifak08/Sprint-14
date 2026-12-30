import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:digital_munshi/models/notification_model.dart';
import 'package:digital_munshi/permissions/business_access.dart';
import 'package:digital_munshi/permissions/business_role.dart';
import 'package:digital_munshi/permissions/permission.dart';
import 'package:digital_munshi/web/browser/browser_stub.dart' as browser;
import 'package:digital_munshi/web/storage/web_save_state.dart';

import 'fakes.dart';

/// Opens a page from the sidebar (the drawer on a phone).
Future<void> _goTo(WidgetTester tester, String page) async {
  final menu = find.byTooltip('Menu');
  if (menu.evaluate().isNotEmpty) {
    await tester.tap(menu);
    await settle(tester);
  }
  await tester.tap(find.widgetWithText(ListTile, page));
  // The pages' code is loaded with real async.
  await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
  await settle(tester);
}

const _sizes = [
  Size(1280, 800),
  Size(1000, 700),
  Size(390, 844),
  Size(320, 640),
];

void main() {
  setUpWeb();

  for (final size in _sizes) {
    testWidgets('every page fits at $size', (tester) async {
      await openWeb(tester, size: size, appOwner: true);
      await _goTo(tester, 'Sales');
      expect(find.text('Record sale'), findsOneWidget);
      expect(find.textContaining('1 sale · PKR 12,500'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _goTo(tester, 'Products');
      expect(find.text('Shirt'), findsOneWidget);
      expect(find.text('2 pcs'), findsOneWidget);
      expect(find.text('Low'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _goTo(tester, 'Expenses');
      expect(find.text('Add expense'), findsOneWidget);
      expect(find.text('Tea'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _goTo(tester, 'Ledger');
      expect(find.text('Lunch'), findsOneWidget);
      expect(find.text('4,300'), findsOneWidget); // 5000 - 700
      expect(tester.takeException(), isNull);

      await _goTo(tester, 'Events');
      expect(find.text('Swat trip'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _goTo(tester, 'Projects');
      expect(find.text('Client app'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  // On Windows, where everything is laid out a little differently.
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);
  for (final (status, onPc, message) in [
    (SaveStatus.saving, false, 'Saving…'),
    (SaveStatus.notSaved, false, 'Keep this page open'),
    (SaveStatus.notSaved, true, 'Saved on this PC'),
  ]) {
    for (final width in [1000.0, 1024.0, 1060.0, 1199.0, 1200.0]) {
      testWidgets('there is room for "$message" at $width', (t) async {
        final state = WebSaveState(
          changes: ValueNotifier(0),
          hasPending: () async => true,
          upload: () async {},
          keepsUnsaved: onPc,
        )..value = status;
        await openWeb(
          t,
          size: Size(width, 700),
          saveState: state,
          updateButton: const SizedBox.square(dimension: 40),
        );
        expect(t.takeException(), isNull);
        final shown = width < 1200 || status == SaveStatus.notSaved
            ? find.byTooltip(RegExp(message))
            : find.text(message);
        expect(shown, findsOneWidget);
      }, variant: windows);
    }
  }

  testWidgets('the sidebar lists only what the role may open', (tester) async {
    final role = BusinessRole(
      id: 'seller',
      label: 'Seller',
      pluralLabel: 'Sellers',
      description: '',
      rank: 1,
      permissions: const {Permission.salesCreate},
    );
    await openWeb(
      tester,
      access: BusinessAccess(userId: 'u2', role: role),
    );
    expect(find.widgetWithText(ListTile, 'Sales'), findsOneWidget);
    for (final hidden in ['Products', 'Expenses', 'Team', 'Projects']) {
      expect(find.widgetWithText(ListTile, hidden), findsNothing);
    }
    await _goTo(tester, 'Sales');
    expect(find.text('Profit'), findsNothing);
    expect(find.textContaining('profit'), findsNothing);
    expect(find.byType(Checkbox), findsNothing); // may not delete
  });

  testWidgets('deletes selected sales after asking', (tester) async {
    await openWeb(tester);
    await _goTo(tester, 'Sales');
    await tester.tap(find.byType(Checkbox).last);
    await settle(tester);
    expect(find.text('1 selected'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Delete'));
    await settle(tester);
    expect(find.text('Delete 1 sale?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(find.text('1 selected'), findsOneWidget);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Delete'));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await settle(tester);
    expect(find.text('No sales yet'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5)); // the toast goes
    await settle(tester);
  });

  testWidgets('search and filters narrow a table', (tester) async {
    await openWeb(tester);
    await _goTo(tester, 'Ledger');
    await tester.enterText(find.byType(TextField), 'lun');
    await settle(tester);
    expect(find.text('Lunch'), findsOneWidget);
    expect(find.text('Pay'), findsNothing);
    await tester.tap(find.byTooltip('Clear search'));
    await settle(tester);
    await tester.tap(find.text('Type'));
    await settle(tester);
    await tester.tap(find.widgetWithText(MenuItemButton, 'Income'));
    await settle(tester);
    expect(find.text('Type: Income'), findsOneWidget);
    expect(find.text('Pay'), findsOneWidget);
    expect(find.text('Lunch'), findsNothing);
  });

  testWidgets('sorts by a column, and exports what is shown', (tester) async {
    await openWeb(tester);
    await _goTo(tester, 'Ledger');
    double y(String text) => tester.getTopLeft(find.text(text)).dy;
    await tester.tap(find.text('Amount'));
    await settle(tester);
    expect(y('Pay'), lessThan(y('Lunch'))); // highest first
    await tester.tap(find.text('Amount'));
    await settle(tester);
    expect(y('Lunch'), lessThan(y('Pay')));

    await tester.tap(find.byIcon(Icons.download_rounded));
    final file = browser.lastDownload!;
    expect(file.name, matches(r'^ledger-\d{4}-\d\d-\d\d\.csv$'));
    final lines = file.text.trim().split('\r\n');
    expect(lines.first, contains('Date,Title,Category'));
    expect(lines[1], '2026-05-01 00:00,Lunch,Food,Cash,,-700');
    expect(lines[2], endsWith(',5000'));
  });

  testWidgets('secrets of projects are not exported', (tester) async {
    await openWeb(tester, appOwner: true);
    await _goTo(tester, 'Projects');
    await tester.tap(find.byIcon(Icons.download_rounded));
    final text = browser.lastDownload!.text;
    expect(text, contains('Client app'));
    expect(text, isNot(contains('secret')));
    expect(text, isNot(contains('1234')));
  });

  testWidgets('searching on the dashboard finds sales and products', (
    tester,
  ) async {
    await openWeb(tester);
    await tester.enterText(find.byType(TextField), 'shirt');
    await tester.runAsync(
      () => Future.delayed(const Duration(milliseconds: 50)),
    );
    await settle(tester);
    expect(find.text('Shirt'), findsOneWidget);
    await tester.tap(find.text('See all (1)'));
    await settle(tester);
    expect(find.text('Add product'), findsOneWidget);
    expect(find.text('Shirt'), findsOneWidget);
  });

  for (final size in [const Size(1280, 800), const Size(390, 844)]) {
    testWidgets('forms open in a panel at $size', (tester) async {
      await openWeb(tester, size: size);
      await _goTo(tester, 'Expenses');
      await tester.tap(find.text('Add expense'));
      await settle(tester);
      expect(find.text('New expense'), findsOneWidget);
      expect(
        tester.getSize(find.byType(SingleChildScrollView).first).width,
        size.width > 600 ? 500 : size.width,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Close'));
      await settle(tester);
      expect(find.text('New expense'), findsNothing);
    });
  }

  testWidgets('shows invites waiting for an answer', (tester) async {
    NotificationModel invite(String id, String status) => NotificationModel(
      id: id,
      userId: 'u1',
      businessId: 'b9',
      type: 'team.invite',
      title: 'Invite',
      body: 'Join $id',
      data: {'status': status},
      createdAt: DateTime(2026),
      isRead: false,
      isSynced: true,
      isDeleted: false,
    );
    invites = [invite('open', 'pending'), invite('old', 'accepted')];
    await openWeb(tester);
    expect(find.text('Join open'), findsOneWidget);
    expect(find.text('Join old'), findsNothing);
  });
}
