// Pictures of the Windows app for the Microsoft Store, with a made-up shop.
// The app shows the website's pages, so these are the real ones. Run from the
// project root:
//
//   flutter test tool/brand/store_pictures_test.dart
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:digital_munshi/cache/sync/cloud_loads.dart';
import 'package:digital_munshi/models/business_model.dart';
import 'package:digital_munshi/models/expense_model.dart';
import 'package:digital_munshi/models/ledger_model.dart';
import 'package:digital_munshi/models/product_model.dart';
import 'package:digital_munshi/models/sale_model.dart';
import 'package:digital_munshi/models/user_model.dart';
import 'package:digital_munshi/providers/business_access_provider/business_access_provider.dart';
import 'package:digital_munshi/providers/business_provider/business_provider.dart';
import 'package:digital_munshi/providers/current_user_provider/current_user_provider.dart';
import 'package:digital_munshi/providers/expense_provider/expense_provider.dart';
import 'package:digital_munshi/providers/ledger_provider/ledger_provider.dart';
import 'package:digital_munshi/providers/notification_provider/notification_provider.dart';
import 'package:digital_munshi/models/notification_model.dart';
import 'package:digital_munshi/providers/product_provider/product_provider.dart';
import 'package:digital_munshi/providers/project_provider/project_provider.dart';
import 'package:digital_munshi/providers/sale_provider/sale_provider.dart';
import 'package:digital_munshi/providers/user_provider/user_provider.dart';
import 'package:digital_munshi/web/web_app.dart';
import 'package:digital_munshi/web/web_auth.dart';
import 'package:digital_munshi/web/web_photo.dart';

import '../../test/web/fakes.dart' show owner, setUpWeb, settle;

final _now = DateTime.now();

/// [days] ago, at a time when shops are open and that has passed.
DateTime _ago(int days, int hour) => days == 0
    ? _now.subtract(Duration(minutes: 20 * (hour - 8)))
    : DateTime(_now.year, _now.month, _now.day - days, hour, hour * 7 % 60);

final _me = UserModel(
  uid: 'u1',
  name: 'Ali Raza',
  email: 'ali@example.com',
  password: '',
  deviceTokens: const [],
  createdAt: DateTime(2026),
  isEmailVerified: true,
  isSynced: true,
);

const _goods = [
  ('Cotton shirt', 850.0, 1450.0, 'Piece', 34.0),
  ('Lawn suit, 3 piece', 2600.0, 3950.0, 'Piece', 18.0),
  ('Khaddar fabric', 420.0, 680.0, 'Meter', 126.0),
  ('Embroidered shawl', 1900.0, 3200.0, 'Piece', 9.0),
  ('Kids kurta', 600.0, 1100.0, 'Piece', 27.0),
  ('Silk dupatta', 480.0, 900.0, 'Piece', 3.0),
  ('Linen trouser', 700.0, 1250.0, 'Piece', 22.0),
];

class _Auth extends Fake implements WebAuth {
  @override
  final account = ValueNotifier<WebAccount?>(
    WebAccount(name: _me.name, email: _me.email, emailVerified: true),
  );
  @override
  final ready = ValueNotifier(true);
  @override
  bool get canUseGoogle => false;
}

class _User extends CurrentUserNotifier {
  @override
  Future<UserModel?> build() async => _me;
  @override
  Future<void> refresh() async {}
}

class _Businesses extends BusinessNotifier {
  @override
  Future<List<BusinessModel>> build() async => [
    BusinessModel(
      id: 'b1',
      name: 'Bismillah Fabrics',
      type: 'Shop',
      currency: 'PKR',
      createdAt: DateTime(2026),
      ownerId: 'u1',
      participantIds: const [],
      settings: const BusinessSettings(defaultDashboardPeriod: 'monthly'),
      isSynced: true,
      isDeleted: false,
    ),
  ];
}

class _Products extends ProductNotifier {
  @override
  Future<List<ProductModel>> build(String businessId) async => [
    for (final (i, (title, cost, price, unit, stock)) in _goods.indexed)
      ProductModel(
        id: 'p$i',
        businessId: businessId,
        title: title,
        isTheya: i.isEven,
        classification: 'Fixed',
        retailPrice: cost,
        msrpPrice: price,
        unitType: unit,
        currentStock: stock,
        isSynced: true,
        isDeleted: false,
      ),
  ];
  @override
  Future<void> loadProducts(String businessId) async {}
}

class _Sales extends SaleNotifier {
  @override
  Future<List<SaleModel>> build(String businessId) async {
    final chance = Random(4);
    return [
      for (var day = 0; day < 30; day++)
        for (var n = 0; n < 2 + chance.nextInt(3); n++)
          () {
            final i = chance.nextInt(_goods.length);
            final (title, cost, price, _, _) = _goods[i];
            final many = 1.0 + chance.nextInt(4);
            return SaleModel(
              id: 's$day-$n',
              businessId: businessId,
              productIds: ['p$i'],
              productTitles: [title],
              soldAtPrice: price * many,
              profit: (price - cost) * many,
              quantity: many,
              measurement: 1,
              dateTime: _ago(day, 18 - n * 2),
              recordedById: 'u1',
              isSynced: true,
              isDeleted: false,
            );
          }(),
    ];
  }

  @override
  Future<void> loadSales(String businessId) async {}
}

class _Expenses extends ExpenseNotifier {
  @override
  Future<List<ExpenseModel>> build(String businessId) async => [
    for (final (i, (category, note, amount, days)) in const [
      ('Tea', null, 650.0, 0),
      ('Utilities', 'Electricity bill', 8400.0, 2),
      ('Transport', 'Delivery to Saddar', 1200.0, 3),
      ('Guests', null, 900.0, 5),
      ('Other', 'Shopping bags', 2300.0, 8),
    ].indexed)
      ExpenseModel(
        id: 'e$i',
        businessId: businessId,
        category: category,
        note: note,
        amount: amount,
        dateTime: _ago(days, 13),
        recordedById: 'u1',
        isSynced: true,
        isDeleted: false,
      ),
  ];
}

class _Ledger extends LedgerNotifier {
  @override
  Future<List<LedgerModel>> build() async => [
    for (final (i, (title, category, amount, days)) in const [
      ('Shop profit', 'Business', 45000.0, 1),
      ('Groceries', 'Food', 6200.0, 1),
      ('Petrol', 'Transport', 3000.0, 2),
      ('School fee', 'Education', 12000.0, 4),
      ('Rent from upstairs', 'Rent', 28000.0, 6),
      ('Medicine', 'Health', 1850.0, 7),
      ('Internet bill', 'Bills', 2600.0, 9),
    ].indexed)
      LedgerModel(
        id: 'l$i',
        title: title,
        amount: amount,
        category: category,
        isIncome: category == 'Business' || category == 'Rent',
        paymentMethod: i.isEven ? 'Cash' : 'Bank',
        isSynced: true,
        isDeleted: false,
        dateTime: _ago(days, 12),
      ),
  ];
}

class _Notifications extends NotificationNotifier {
  @override
  Future<List<NotificationModel>> build() async => [];
}

Future<void> _picture(WidgetTester tester, String name) async {
  final view = tester.binding.renderViews.first;
  await tester.runAsync(() async {
    final layer = view.debugLayer! as OffsetLayer;
    final image = await layer.toImage(Offset.zero & const Size(1920, 1080));
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('apps/windows/store/pictures/$name.png')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

void main() {
  setUpWeb();
  setUpAll(() async {
    final file = File(
      '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/'
      'material_fonts/MaterialIcons-Regular.otf',
    );
    final icons = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
    await icons.load();
  });

  testWidgets('pictures for the Microsoft Store', (tester) async {
    debugDisableShadows = false;
    tester.view.devicePixelRatio = 1.5;
    tester.view.physicalSize = const Size(1920, 1080);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentUserProvider.overrideWith(_User.new),
          storedPhotoProvider.overrideWith((ref, uid) async => null),
          notificationProvider.overrideWith(_Notifications.new),
          isAppOwnerProvider.overrideWithValue(false),
          userProfileProvider.overrideWith((ref, id) async => _me),
          ledgerProvider.overrideWith(_Ledger.new),
          businessProvider.overrideWith(_Businesses.new),
          businessAccessProvider('b1').overrideWithValue(owner),
          saleProvider('b1').overrideWith(_Sales.new),
          productProvider('b1').overrideWith(_Products.new),
          expenseProvider('b1').overrideWith(_Expenses.new),
        ],
        child: WebApp(auth: _Auth()),
      ),
    );
    await settle(tester);
    // As if everything has just been downloaded.
    [
      CloudLoads.user,
      CloudLoads.businesses,
      CloudLoads.ledger,
      CloudLoads.sales('b1'),
      CloudLoads.products('b1'),
      CloudLoads.expenses('b1'),
    ].forEach(CloudLoads.done);
    await settle(tester);
    await _picture(tester, '1-overview');
    for (final (page, name) in [
      ('Sales', '2-sales'),
      ('Products', '3-products'),
      ('Ledger', '4-ledger'),
    ]) {
      await tester.tap(find.widgetWithText(ListTile, page));
      await settle(tester);
      await _picture(tester, name);
    }
    debugDisableShadows = true;
  });
}
