import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:digital_munshi/cache/sync/cloud_loads.dart';
import 'package:digital_munshi/models/business_model.dart';
import 'package:digital_munshi/models/expense_model.dart';
import 'package:digital_munshi/models/product_model.dart';
import 'package:digital_munshi/models/sale_model.dart';
import 'package:digital_munshi/models/user_model.dart';
import 'package:digital_munshi/permissions/business_access.dart';
import 'package:digital_munshi/permissions/business_role.dart';
import 'package:digital_munshi/permissions/permission.dart';
import 'package:digital_munshi/providers/business_access_provider/business_access_provider.dart';
import 'package:digital_munshi/providers/business_provider/business_provider.dart';
import 'package:digital_munshi/providers/current_user_provider/current_user_provider.dart';
import 'package:digital_munshi/providers/expense_provider/expense_provider.dart';
import 'package:digital_munshi/providers/product_provider/product_provider.dart';
import 'package:digital_munshi/providers/sale_provider/sale_provider.dart';
import 'package:digital_munshi/web/web_app.dart';
import 'package:digital_munshi/web/web_auth.dart';

/// What the fake cloud does, and what was asked of it.
bool _online = true;
List<String> _fetched = [];

void _load(String what, String key) {
  _fetched.add(what);
  Future(() => _online ? CloudLoads.done(key) : CloudLoads.failed(key));
}

BusinessModel _business(String id, String name) => BusinessModel(
  id: id,
  name: name,
  type: 'Shop',
  currency: 'PKR',
  createdAt: DateTime(2026),
  ownerId: 'u1',
  participantIds: const [],
  settings: const BusinessSettings(defaultDashboardPeriod: 'all'),
  isSynced: true,
  isDeleted: false,
);

class _User extends CurrentUserNotifier {
  @override
  Future<UserModel?> build() async => UserModel(
    uid: 'u1',
    name: 'Ali',
    email: 'ali@mail.com',
    password: '',
    deviceTokens: const [],
    createdAt: DateTime(2026),
    isEmailVerified: true,
    isSynced: true,
  );
}

class _Businesses extends BusinessNotifier {
  @override
  Future<List<BusinessModel>> build() async {
    _load('businesses', CloudLoads.businesses);
    return [_business('b1', 'Web test'), _business('b2', 'Second shop')];
  }
}

class _Sales extends SaleNotifier {
  @override
  Future<List<SaleModel>> build(String businessId) async {
    _load('sales $businessId', CloudLoads.sales(businessId));
    return [
      SaleModel(
        id: 's1',
        businessId: businessId,
        productIds: const [],
        productTitles: const [],
        soldAtPrice: businessId == 'b1' ? 12500 : 700,
        profit: 4000,
        quantity: 1,
        measurement: 1,
        dateTime: DateTime.now(),
        isSynced: true,
        isDeleted: false,
      ),
    ];
  }

  @override
  Future<void> loadSales(String businessId) async =>
      _load('sales $businessId', CloudLoads.sales(businessId));
}

class _Products extends ProductNotifier {
  @override
  Future<List<ProductModel>> build(String businessId) async {
    _load('products', CloudLoads.products(businessId));
    return [
      ProductModel(
        id: 'p1',
        businessId: businessId,
        title: 'Shirt',
        isTheya: true,
        classification: 'Fixed',
        retailPrice: 450,
        msrpPrice: 900,
        unitType: 'Piece',
        currentStock: 2,
        isSynced: true,
        isDeleted: false,
      ),
    ];
  }

  @override
  Future<void> loadProducts(String businessId) async =>
      _load('products', CloudLoads.products(businessId));
}

class _Expenses extends ExpenseNotifier {
  @override
  Future<List<ExpenseModel>> build(String businessId) async {
    _load('expenses', CloudLoads.expenses(businessId));
    return [
      ExpenseModel(
        id: 'e1',
        businessId: businessId,
        category: 'Tea',
        amount: 1500,
        dateTime: DateTime.now(),
        recordedById: 'u1',
        isSynced: true,
        isDeleted: false,
      ),
    ];
  }
}

class _Auth implements WebAuth {
  @override
  final account = ValueNotifier<WebAccount?>(
    const WebAccount(name: 'Ali', email: 'ali@mail.com', emailVerified: true),
  );
  @override
  final ready = ValueNotifier(true);
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final _owner = BusinessAccess(userId: 'u1', role: BusinessRoles.owner);

Future<void> _open(
  WidgetTester tester, {
  Size size = const Size(1280, 800),
  BusinessAccess? access,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        currentUserProvider.overrideWith(_User.new),
        businessProvider.overrideWith(_Businesses.new),
        for (final id in ['b1', 'b2']) ...[
          businessAccessProvider(id).overrideWithValue(access ?? _owner),
          saleProvider(id).overrideWith(_Sales.new),
          productProvider(id).overrideWith(_Products.new),
          expenseProvider(id).overrideWith(_Expenses.new),
        ],
      ],
      child: WebApp(auth: _Auth()),
    ),
  );
  await _settle(tester);
}

/// The glass backdrop never settles, so pump a fixed time.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  setUpAll(() async {
    final dir =
        '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
    final loader = FontLoader('Roboto');
    for (final weight in ['Regular', 'Medium', 'Bold']) {
      final bytes = File('$dir/Roboto-$weight.ttf').readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    CloudLoads.clear();
    _online = true;
    _fetched = [];
  });

  for (final size in [
    const Size(1280, 800),
    const Size(1000, 700),
    const Size(768, 1024),
    const Size(390, 844),
    const Size(320, 640),
  ]) {
    testWidgets('owner sees all figures at $size', (tester) async {
      await _open(tester, size: size);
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
    await _open(
      tester,
      access: BusinessAccess(userId: 'u2', role: role),
    );
    expect(find.text('PKR 12,500'), findsOneWidget);
    expect(find.text('Low stock now'), findsOneWidget);
    expect(find.textContaining('profit'), findsNothing);
    expect(find.text('PKR 1,500'), findsNothing); // expenses
    expect(find.textContaining('Sales and expenses'), findsNothing);
    expect(find.text('PKR 900'), findsNothing); // stock at cost
    expect(_fetched, isNot(contains('expenses')));
  });

  testWidgets('fetches nothing until the role is known', (tester) async {
    await _open(tester, access: BusinessAccess.none);
    expect(_fetched, ['businesses']);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('a failed load shows an error, not zeros', (tester) async {
    _online = false;
    await _open(tester);
    expect(find.text("Couldn't load Web test"), findsOneWidget);
    expect(find.textContaining('PKR'), findsNothing);

    _online = true;
    await tester.tap(find.text('Try again'));
    await _settle(tester);
    expect(find.text('PKR 12,500'), findsOneWidget);
  });

  testWidgets('a failed refresh keeps the figures and says so', (tester) async {
    await _open(tester);
    _online = false;
    await tester.tap(find.byTooltip('Refresh'));
    await _settle(tester);
    expect(find.text('PKR 12,500'), findsOneWidget);
    expect(find.textContaining("Couldn't refresh"), findsOneWidget);
  });

  testWidgets('switches business and opens it next time', (tester) async {
    await _open(tester);
    await tester.tap(find.byTooltip('Switch business'));
    await _settle(tester);
    await tester.tap(find.text('Second shop'));
    await _settle(tester);
    expect(find.text('PKR 700'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), {'web_last_business'}); // nothing else is stored
    expect(prefs.getString('web_last_business'), 'b2');

    await tester.pumpWidget(const SizedBox());
    await _open(tester);
    expect(find.text('PKR 700'), findsOneWidget);
  });

  testWidgets('changes the period', (tester) async {
    await _open(tester);
    expect(find.text('All time'), findsOneWidget);
    await tester.tap(find.text('All time'));
    await _settle(tester);
    await tester.tap(find.text('Today'));
    await _settle(tester);
    expect(find.text('PKR 12,500'), findsOneWidget);
    // The day before had nothing.
    await tester.tap(find.byTooltip('Earlier'));
    await _settle(tester);
    expect(find.text('Yesterday'), findsOneWidget);
    expect(find.text('0 sales'), findsOneWidget);
  });

  testWidgets('charts can be read as tables', (tester) async {
    await _open(tester);
    await tester.tap(find.byTooltip('Show as table').last);
    await _settle(tester);
    expect(find.text('PKR 12,500'), findsNWidgets(2)); // card and table
    expect(tester.takeException(), isNull);
  });

  testWidgets('phones get the menu as a drawer', (tester) async {
    await _open(tester, size: const Size(390, 844));
    expect(find.text('Dashboard'), findsNothing);
    await tester.tap(find.byTooltip('Menu'));
    await _settle(tester);
    expect(find.text('Dashboard'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
