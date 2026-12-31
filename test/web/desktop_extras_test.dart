import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:digital_munshi/models/business_model.dart';
import 'package:digital_munshi/models/sale_model.dart';
import 'package:digital_munshi/permissions/business_access.dart';
import 'package:digital_munshi/permissions/business_role.dart';
import 'package:digital_munshi/views/business_views/add_update_product_view.dart';
import 'package:digital_munshi/views/business_views/add_update_sale_view.dart';
import 'package:digital_munshi/web/desktop_extras.dart';

import 'fakes.dart';

class _Extras extends DesktopExtras {
  final reports = <Report>[];
  final receipts = <String>[];
  final imports = <String>[];

  @override
  Future<void> saveReport(Report report) async => reports.add(report);
  @override
  Future<void> saveReceipt(BusinessModel business, SaleModel sale) async =>
      receipts.add('${business.name} ${sale.id}');
  @override
  void importProducts(BuildContext context, BusinessModel business) =>
      imports.add(business.name);
  @override
  Widget chatsPage() => const Text('The chats');
  @override
  Widget unreadChats() => const Text('3');
  @override
  Future<bool> openFile(String path) async => true;
}

void main() {
  setUpWeb();
  late _Extras extras;
  setUp(() => DesktopExtras.app = extras = _Extras());
  tearDown(() => DesktopExtras.app = null);

  /// The pages' code is loaded with real async.
  Future<void> load(WidgetTester tester) async {
    await tester.runAsync(
      () => Future.delayed(const Duration(milliseconds: 50)),
    );
    await settle(tester);
  }

  Future<void> goTo(WidgetTester tester, String page) async {
    await tester.tap(find.widgetWithText(ListTile, page));
    await load(tester);
  }

  Future<void> press(
    WidgetTester tester,
    LogicalKeyboardKey key, {
    bool ctrl = false,
  }) async {
    if (ctrl) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(key);
    if (ctrl) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await load(tester);
  }

  const n = LogicalKeyboardKey.keyN;
  const f = LogicalKeyboardKey.keyF;
  const esc = LogicalKeyboardKey.escape;
  final saleForm = find.byType(AddUpdateSaleView);

  testWidgets('Ctrl+N opens a sale, or what the page adds', (tester) async {
    await openWeb(tester);
    await press(tester, n, ctrl: true);
    expect(saleForm, findsOneWidget);
    // Once is enough.
    await press(tester, n, ctrl: true);
    expect(saleForm, findsOneWidget);
    // Nothing was filled in: that second Ctrl+N is a key, so it asks.
    await press(tester, esc);
    expect(find.text('Close without saving?'), findsOneWidget);
    await tester.tap(find.text('Close').last);
    await settle(tester);
    expect(saleForm, findsNothing);

    await goTo(tester, 'Products');
    await press(tester, n, ctrl: true);
    expect(find.byType(AddUpdateProductView), findsOneWidget);
    await press(tester, esc); // untouched: closes at once
    expect(find.byType(AddUpdateProductView), findsNothing);
    expect(find.text('Shirt'), findsOneWidget); // still on Products

    await goTo(tester, 'Expenses');
    await press(tester, n, ctrl: true);
    expect(find.text('New expense'), findsOneWidget);
    await press(tester, esc);

    await goTo(tester, 'Ledger');
    await press(tester, n, ctrl: true);
    expect(find.text('Lunch'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Esc keeps a form that was filled in', (tester) async {
    await openWeb(tester);
    await goTo(tester, 'Expenses');
    await press(tester, n, ctrl: true);
    await tester.enterText(find.byType(TextField).last, '500');
    await tester.tap(find.byType(TextField).last);
    await press(tester, esc);
    expect(find.text('Close without saving?'), findsOneWidget);
    await press(tester, esc); // closes only the question
    expect(find.text('Close without saving?'), findsNothing);
    expect(find.text('New expense'), findsOneWidget);
    expect(find.text('500'), findsOneWidget);
  });

  testWidgets('Esc closes a panel, and leaves the page', (tester) async {
    await openWeb(tester);
    await goTo(tester, 'Products');
    await tester.tap(find.byTooltip('Switch business'));
    await settle(tester);
    await tester.tap(find.text('Activity log'));
    await load(tester);
    tester.takeException(); // the log itself isn't faked
    expect(find.byType(ModalBarrier), findsNWidgets(2));
    await press(tester, esc);
    expect(find.byType(ModalBarrier), findsOneWidget);
    expect(find.text('Shirt'), findsOneWidget);
  });

  testWidgets('Ctrl+F searches, Esc clears it, F5 refreshes', (tester) async {
    await openWeb(tester);
    await goTo(tester, 'Products');
    await press(tester, f, ctrl: true);
    tester.testTextInput.enterText('nothing like it');
    await settle(tester);
    expect(find.text('No products match'), findsOneWidget);
    await press(tester, esc);
    expect(find.text('Shirt'), findsOneWidget);
    fetched.clear();
    await press(tester, LogicalKeyboardKey.f5);
    expect(fetched, contains('products'));
  });

  testWidgets('a role that can only look adds nothing', (tester) async {
    await openWeb(
      tester,
      access: BusinessAccess(
        userId: 'u1',
        role: const BusinessRole(
          id: 'viewer',
          label: 'Viewer',
          pluralLabel: 'Viewers',
          description: '',
          rank: 0,
          permissions: {},
        ),
      ),
    );
    await press(tester, n, ctrl: true);
    expect(saleForm, findsNothing);
  });

  testWidgets('receipts, lists and the overview as PDF', (tester) async {
    await openWeb(tester);
    await tester.tap(find.text('Save report (PDF)'));
    final overview = extras.reports.single;
    expect(overview.detail, 'Web test · All time');
    expect(overview.total, contains('Sales PKR 12,500'));
    expect(overview.total, contains('Net profit PKR 2,500'));
    expect(overview.rows.single.sublist(1), ['PKR 12,500', 'PKR 1,500']);

    await goTo(tester, 'Sales');
    await tester.tap(find.byTooltip('Save receipt (PDF)'));
    expect(extras.receipts, ['Web test s1']);
    expect(saleForm, findsNothing); // not opened as well

    await goTo(tester, 'Products');
    await tester.tap(find.byTooltip('Save as a file'));
    await settle(tester);
    await tester.tap(find.text('PDF'));
    await settle(tester);
    final products = extras.reports.last;
    expect(products.title, 'Products');
    expect(products.detail, 'Web test');
    expect(products.rows.single.first, 'Shirt');
    expect(products.columns.length, products.rows.single.length);

    await tester.tap(find.text('From Excel'));
    expect(extras.imports, ['Web test']);
  });

  for (final size in const [Size(1280, 800), Size(1000, 700), Size(760, 560)]) {
    testWidgets('it all fits at $size', (tester) async {
      await openWeb(tester, size: size, appOwner: true);
      expect(tester.takeException(), isNull);
      for (final page in ['Sales', 'Products', 'Expenses', 'Ledger']) {
        final menu = find.byTooltip('Menu');
        if (menu.evaluate().isNotEmpty) {
          await tester.tap(menu);
          await settle(tester);
        }
        await goTo(tester, page);
        expect(tester.takeException(), isNull, reason: page);
      }
    });
  }

  testWidgets('the website has none of it', (tester) async {
    DesktopExtras.app = null;
    await openWeb(tester);
    expect(find.text('Save report (PDF)'), findsNothing);
    await press(tester, n, ctrl: true);
    expect(saleForm, findsNothing);
    await goTo(tester, 'Sales');
    expect(find.byTooltip('Save receipt (PDF)'), findsNothing);
    expect(find.byTooltip('Export to a spreadsheet (CSV)'), findsOneWidget);
    await goTo(tester, 'Products');
    expect(find.text('From Excel'), findsNothing);
  });
}
