import 'dart:async';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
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
import 'package:digital_munshi/providers/business_access_provider/business_access_provider.dart';
import 'package:digital_munshi/providers/business_provider/business_provider.dart';
import 'package:digital_munshi/providers/current_user_provider/current_user_provider.dart';
import 'package:digital_munshi/providers/expense_provider/expense_provider.dart';
import 'package:digital_munshi/providers/product_provider/product_provider.dart';
import 'package:digital_munshi/providers/sale_provider/sale_provider.dart';
import 'package:digital_munshi/web/storage/web_save_state.dart';
import 'package:digital_munshi/web/web_address.dart';
import 'package:digital_munshi/web/web_app.dart';
import 'package:digital_munshi/web/web_auth.dart';
import 'package:digital_munshi/web/web_photo.dart';
import 'package:digital_munshi/models/event_ledger_model.dart';
import 'package:digital_munshi/models/event_participant_model.dart';
import 'package:digital_munshi/models/event_transaction_model.dart';
import 'package:digital_munshi/models/ledger_model.dart';
import 'package:digital_munshi/models/notification_model.dart';
import 'package:digital_munshi/models/project_model.dart';
import 'package:digital_munshi/providers/event_ledger_provider/event_ledger_provider.dart';
import 'package:digital_munshi/providers/ledger_provider/ledger_provider.dart';
import 'package:digital_munshi/providers/notification_provider/notification_provider.dart';
import 'package:digital_munshi/providers/project_provider/project_provider.dart';
import 'package:digital_munshi/providers/user_provider/user_provider.dart';

/// What the fake cloud does, and what was asked of it.
bool online = true;

/// Downloads that never give an answer.
bool hanging = false;
List<String> fetched = [];

void _load(String what, String key) {
  fetched.add(what);
  if (hanging) return;
  Future(() => online ? CloudLoads.done(key) : CloudLoads.failed(key));
}

/// Notifications to start with.
List<NotificationModel> invites = [];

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

final _ali = UserModel(
  uid: 'u1',
  name: 'Ali',
  email: 'ali@mail.com',
  password: '',
  deviceTokens: const [],
  createdAt: DateTime(2026),
  isEmailVerified: true,
  isSynced: true,
);

class _User extends CurrentUserNotifier {
  @override
  Future<UserModel?> build() async {
    _load('user', CloudLoads.user);
    fetched.remove('user'); // always first: not worth listing
    return _ali;
  }

  @override
  Future<void> refresh() async => _load('user', CloudLoads.user);

  @override
  Future<void> updateName(String name) async =>
      state = AsyncData(state.value!.copyWith(name: name));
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
  Future<int> deleteSales(Set<String> ids, String businessId) async {
    state = AsyncData([
      for (final s in state.value!)
        if (!ids.contains(s.id)) s,
    ]);
    return ids.length;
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

class _Notifications extends NotificationNotifier {
  @override
  FutureOr<List<NotificationModel>> build() => invites;
}

class _Ledger extends LedgerNotifier {
  @override
  Future<List<LedgerModel>> build() async {
    _load('ledger', CloudLoads.ledger);
    LedgerModel entry(String id, String title, double amount, bool income) =>
        LedgerModel(
          id: id,
          title: title,
          amount: amount,
          category: income ? 'Salary' : 'Food',
          isIncome: income,
          paymentMethod: 'Cash',
          isSynced: true,
          isDeleted: false,
          dateTime: DateTime(2026, 5, 1),
        );
    return [entry('l1', 'Pay', 5000, true), entry('l2', 'Lunch', 700, false)];
  }
}

class _Events extends EventLedgerNotifier {
  @override
  Future<List<EventLedgerModel>> build() async {
    _load('events', CloudLoads.events);
    return [
      EventLedgerModel(
        id: 'ev1',
        title: 'Swat trip',
        creatorId: 'u1',
        type: 'trip',
        createdAt: DateTime(2026),
        isSynced: true,
      ),
    ];
  }
}

class _Roster extends EventParticipantsRoster {
  @override
  FutureOr<List<EventParticipantModel>> build(String eventId) => [];
}

class _Transactions extends ActiveEventTransactions {
  @override
  FutureOr<List<EventTransactionModel>> build(String eventId) => [];
}

class _Projects extends ProjectNotifier {
  @override
  Future<List<ProjectModel>> build() async {
    _load('projects', CloudLoads.projects);
    return [
      ProjectModel(
        id: 'pr1',
        appName: 'Client app',
        owner: 'Bilal',
        amountPkr: 20000,
        email: 'client@mail.com',
        password: 'top-secret',
        keystorePassword: 'key-secret',
        backupCodes: const ['1234 5678'],
        createdAt: DateTime(2026, 4),
        endDate: DateTime(2026, 4),
        paymentStatus: PaymentStatus.unpaid,
        isSynced: true,
      ),
    ];
  }
}

/// What was asked of the sign-in.
List<String> authCalls = [];

class _Auth implements WebAuth {
  _Auth({bool google = false})
    : account = ValueNotifier(
        WebAccount(
          name: 'Ali',
          email: 'ali@mail.com',
          emailVerified: true,
          hasPassword: !google,
          hasGoogle: google,
        ),
      );

  @override
  final ValueNotifier<WebAccount?> account;

  @override
  Future<void> resetPassword(String email) async =>
      authCalls.add('reset $email');

  @override
  bool get canUseGoogle => true;

  @override
  Future<bool> connectGoogle() async {
    authCalls.add('connect Google');
    return true;
  }

  @override
  Future<bool> setPassword(String password) async {
    authCalls.add('set $password');
    return true;
  }

  @override
  final ready = ValueNotifier(true);
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final owner = BusinessAccess(userId: 'u1', role: BusinessRoles.owner);

Future<void> openWeb(
  WidgetTester tester, {
  Size size = const Size(1280, 800),
  BusinessAccess? access,
  bool appOwner = false,
  String address = '/',
  bool googleAccount = false,
  WebSaveState? saveState,
  Widget? updateButton,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        currentUserProvider.overrideWith(_User.new),
        if (saveState != null)
          webSaveStateProvider.overrideWithValue(saveState),
        storedPhotoProvider.overrideWith((ref, uid) async => null),
        notificationProvider.overrideWith(_Notifications.new),
        isAppOwnerProvider.overrideWithValue(appOwner),
        userProfileProvider.overrideWith((ref, id) async => _ali),
        ledgerProvider.overrideWith(_Ledger.new),
        eventLedgerProvider.overrideWith(_Events.new),
        projectProvider.overrideWith(_Projects.new),
        // ignore: deprecated_member_use
        eventParticipantsRosterProvider.overrideWith(_Roster.new),
        // ignore: deprecated_member_use
        activeEventTransactionsProvider.overrideWith(_Transactions.new),
        businessProvider.overrideWith(_Businesses.new),
        for (final id in ['b1', 'b2']) ...[
          businessAccessProvider(id).overrideWithValue(access ?? owner),
          saleProvider(id).overrideWith(_Sales.new),
          productProvider(id).overrideWith(_Products.new),
          expenseProvider(id).overrideWith(_Expenses.new),
        ],
      ],
      child: WebApp(
        auth: _Auth(google: googleAccount),
        address: WebAddress.parse(address),
        updateButton: updateButton,
      ),
    ),
  );
  await settle(tester);
}

/// Pumps a fixed time: loading spinners never settle.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

/// For the start of `main`: a real font, and a fresh fake cloud per test.
void setUpWeb() {
  setUpAll(() async {
    // Some providers look up Firebase when created, even when faked here.
    TestWidgetsFlutterBinding.ensureInitialized();
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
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
    online = true;
    hanging = false;
    fetched = [];
    invites = [];
    authCalls = [];
  });
}
