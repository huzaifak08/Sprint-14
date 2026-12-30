import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:digital_munshi/models/expense_model.dart';
import 'package:digital_munshi/models/sale_model.dart';
import 'package:digital_munshi/providers/app_provider_container.dart';
import 'package:digital_munshi/providers/auth_provider/auth_provider.dart';
import 'package:digital_munshi/providers/expense_provider/expense_provider.dart';
import 'package:digital_munshi/providers/sale_provider/sale_provider.dart';
import 'package:digital_munshi_windows/start/start_app.dart';

import 'cloud.dart';

/// The trial's question, on real Windows with real Firebase libraries and
/// local servers: does what's entered offline survive closing the app, and
/// reach the cloud once?
///
/// Run twice, as two starts of the app: first with RUN=1, then with RUN=2.
/// RUN=3, on its own, saves a lot to find rare crashes.
const _run = int.fromEnvironment('RUN');

/// Stands in for Windows' own answer: a test can't unplug the PC.
class _Connection extends ConnectivityPlatform {
  bool online = _run != 2;

  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => [
    online ? ConnectivityResult.ethernet : ConnectivityResult.none,
  ];

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged =>
      const Stream.empty();
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  final connection = _Connection();
  ConnectivityPlatform.instance = connection;

  Future<void> goOnline(bool online) async {
    connection.online = online;
    final firestore = FirebaseFirestore.instance;
    await (online ? firestore.enableNetwork() : firestore.disableNetwork());
  }

  Future<void> connect() async {
    await FirebaseAuth.instance.useAuthEmulator(Cloud.host, Cloud.authPort);
    FirebaseFirestore.instance.useFirestoreEmulator(
      Cloud.host,
      Cloud.firestorePort,
    );
    if (!connection.online) await goOnline(false);
    // Left over from an earlier test on this PC.
    if (_run != 2) await FirebaseAuth.instance.signOut();
  }

  /// Keeps the app running until [ready].
  Future<void> until(
    WidgetTester tester,
    String what,
    Future<bool> Function() ready,
  ) async {
    final limit = DateTime.now().add(const Duration(seconds: 40));
    while (!await ready()) {
      if (DateTime.now().isAfter(limit)) {
        final shown = [
          for (final t in find.byType(Text).evaluate())
            (t.widget as Text).data ?? '',
        ];
        fail('Never happened: $what. On screen: ${shown.join(' | ')}');
      }
      await tester.pump(const Duration(milliseconds: 200));
    }
    debugPrint('OK $what');
  }

  Future<void> untilShown(WidgetTester tester, String text) => until(
    tester,
    'shows "$text"',
    () async => find.text(text).evaluate().isNotEmpty,
  );

  T read<T>(dynamic provider) =>
      AppProviderContainer.instance.read(provider) as T;

  Future<void> addSale(String title) {
    final uid = FirebaseAuth.instance.currentUser!.uid;
    return read<SaleNotifier>(
      saleProvider(Cloud.businessId).notifier,
    ).recordSale(
      SaleModel(
        id: title.replaceAll(' ', '-'),
        businessId: Cloud.businessId,
        productIds: const ['p1'],
        productTitles: [title],
        soldAtPrice: 1000,
        profit: 0,
        quantity: 1,
        measurement: 1,
        dateTime: DateTime.now(),
        recordedById: uid,
        isSynced: false,
        isDeleted: false,
      ),
    );
  }

  Future<void> addExpense(String category) {
    final uid = FirebaseAuth.instance.currentUser!.uid;
    return read<ExpenseNotifier>(
      expenseProvider(Cloud.businessId).notifier,
    ).addExpense(
      ExpenseModel(
        id: category.replaceAll(' ', '-'),
        businessId: Cloud.businessId,
        category: category,
        amount: 200,
        dateTime: DateTime.now(),
        recordedById: uid,
        isSynced: false,
        isDeleted: false,
      ),
    );
  }

  testWidgets('signs in, reads, saves, and keeps offline entries', (
    tester,
  ) async {
    await Cloud.seed();
    await startApp(connect: connect);

    // A wrong password first.
    await untilShown(tester, 'SIGN IN');
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), Cloud.email);
    await tester.enterText(fields.at(1), 'wrong-password');
    await tester.tap(find.text('SIGN IN'));
    await until(
      tester,
      'a wrong password is refused in words',
      () async => find
          .textContaining('Incorrect email or password')
          .evaluate()
          .isNotEmpty,
    );
    expect(FirebaseAuth.instance.currentUser, isNull);

    await untilShown(tester, 'SIGN IN');
    // Like a person: the button has the focus now, and enterText alone
    // wouldn't take it back.
    await tester.tap(fields.at(1));
    await tester.pump();
    await tester.enterText(fields.at(1), Cloud.password);
    expect(
      tester.widget<TextField>(fields.at(1)).controller!.text,
      Cloud.password,
    );
    await tester.tap(find.text('SIGN IN'));

    // Reading.
    await untilShown(tester, 'Record sale');
    await untilShown(tester, 'Sale from the phone');

    // The phone's own forms open.
    for (final button in ['Record sale', 'Add expense']) {
      await tester.tap(find.text(button).first);
      await tester.pumpAndSettle();
      debugPrint('OPEN $button');
      expect(tester.takeException(), isNull);
      Navigator.of(
        tester.element(find.text('Digital Munshi · Windows trial')),
        rootNavigator: true,
      ).pop();
      await tester.pumpAndSettle();
    }

    // Saving online.
    debugPrint('SAVE sale');
    await addSale('Online sale');
    debugPrint('SAVE expense');
    await addExpense('Online tea');
    await until(
      tester,
      'online entries are in the cloud',
      () async =>
          (await Cloud.sales()).contains('Online sale') &&
          (await Cloud.expenses()).contains('Online tea'),
    );
    await untilShown(tester, 'All saved');

    // The expense list shows what's in the cache once an upload ends, and an
    // expense added at that very moment is missing until the next refresh.
    // That's in the shared code, on phones too, and not what this tests.
    await until(
      tester,
      'the list knows that the expense is in the cloud',
      () async => read<AsyncValue<List<ExpenseModel>>>(
        expenseProvider(Cloud.businessId),
      ).value!.every((e) => e.isSynced),
    );

    // Saving offline.
    await goOnline(false);
    await addSale('Offline sale');
    await addExpense('Offline tea');
    await untilShown(tester, 'Offline sale');
    await untilShown(tester, 'Offline tea');
    await untilShown(tester, 'Offline · saved on this PC');
    expect(await Cloud.sales(), isNot(contains('Offline sale')));
    expect(await Cloud.expenses(), isNot(contains('Offline tea')));
  }, skip: _run != 1);

  testWidgets('after closing: still there offline, then uploaded once', (
    tester,
  ) async {
    await startApp(connect: connect);

    // Still signed in, with nothing but what's on this PC.
    await untilShown(tester, 'Offline sale');
    await untilShown(tester, 'Offline tea');
    await untilShown(tester, 'Sale from the phone');
    await untilShown(tester, 'Offline · saved on this PC');
    expect(await Cloud.sales(), isNot(contains('Offline sale')));

    await goOnline(true);
    await untilShown(tester, 'All saved');
    await until(
      tester,
      'offline entries are in the cloud',
      () async =>
          (await Cloud.sales()).contains('Offline sale') &&
          (await Cloud.expenses()).contains('Offline tea'),
    );
    expect(await Cloud.sales(), hasLength(3)); // each only once
    expect(await Cloud.expenses(), hasLength(2));
    expect(await Cloud.pushTokens(), ['phone']);

    await tester.tap(find.byTooltip('Sign out'));
    await untilShown(tester, 'SIGN IN');
    await until(
      tester,
      'signed out of Firebase too', // a moment after the page changes
      () async => FirebaseAuth.instance.currentUser == null,
    );
  }, skip: _run != 2);

  testWidgets('many entries in a row, with the connection coming and going', (
    tester,
  ) async {
    const rounds = 60;
    await Cloud.seed();
    await startApp(connect: connect);
    await untilShown(tester, 'SIGN IN');
    await read<AuthController>(
      authControllerProvider.notifier,
    ).signIn(Cloud.email, Cloud.password);
    await untilShown(tester, 'Sale from the phone');

    for (var i = 1; i <= rounds; i++) {
      final offline = i % 5 == 0;
      if (offline) await goOnline(false);
      await Future.wait([addSale('Sale $i'), addExpense('Tea $i')]);
      await tester.pump(const Duration(milliseconds: 50));
      if (offline) await goOnline(true);
      debugPrint('ROUND $i');
    }
    await until(
      tester,
      'every entry is in the cloud once',
      () async =>
          (await Cloud.sales()).length == rounds + 1 &&
          (await Cloud.expenses()).length == rounds,
    );
  }, skip: _run != 3);
}
