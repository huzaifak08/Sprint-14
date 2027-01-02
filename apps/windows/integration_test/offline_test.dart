import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:digital_munshi/cache/init_cache.dart';
import 'package:digital_munshi/cache/sync/cloud_loads.dart';
import 'package:digital_munshi/cache/tables/sale_table.dart';
import 'package:digital_munshi/models/expense_model.dart';
import 'package:digital_munshi/models/sale_model.dart';
import 'package:digital_munshi/models/savings_entry_model.dart';
import 'package:digital_munshi/providers/auth_provider/auth_provider.dart';
import 'package:digital_munshi/providers/expense_provider/expense_provider.dart';
import 'package:digital_munshi/providers/sale_provider/sale_provider.dart';
import 'package:digital_munshi/services/savings_reminder_service.dart';
import 'package:digital_munshi/web/desktop_extras.dart';
import 'package:digital_munshi/web/storage/web_save_state.dart';
import 'package:digital_munshi_windows/pdf/pdf_fonts.dart';
import 'package:digital_munshi_windows/pdf/report_pdf.dart';
import 'package:digital_munshi_windows/start/start_app.dart';

import 'app.dart';
import 'cloud.dart';

/// The website's pages on real Windows, with real Firebase libraries and local
/// servers: do they work, does what's entered offline survive closing the app,
/// and does it reach the cloud once?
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
    await useLocalServers();
    if (!connection.online) await goOnline(false);
    // Left over from an earlier test on this PC.
    if (_run != 2) await FirebaseAuth.instance.signOut();
  }

  final onThisPc = find.byTooltip(RegExp('^Saved on this PC'));

  bool saved() =>
      read<WebSaveState>(webSaveStateProvider).value == SaveStatus.saved;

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

    // Someone new makes an account, verifies it and signs out.
    await untilShown(tester, 'SIGN IN');
    final fields = find.byType(TextField);
    await tester.tap(find.text('Create account'));
    await untilShown(tester, 'CREATE ACCOUNT');
    for (final (i, text) in [
      'Sara Khan',
      'sara@mail.com',
      Cloud.password,
      Cloud.password,
    ].indexed) {
      await tester.enterText(fields.at(i), text);
    }
    await picture(tester, 'sign-up');
    await tester.tap(find.text('CREATE ACCOUNT'));
    await untilShown(tester, 'Verify your email');
    expect(
      await Cloud.profileName(FirebaseAuth.instance.currentUser!.uid),
      'Sara Khan',
    );
    await Cloud.verifyEmail('sara@mail.com');
    await untilShown(tester, 'No businesses yet');
    await tester.tap(find.byTooltip('Account'));
    await untilShown(tester, 'Sign out');
    await tester.tap(find.text('Sign out'));

    // A wrong password first.
    await untilShown(tester, 'SIGN IN');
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
    await picture(tester, 'sign-in');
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

    // Every page opens, with what's in the cloud.
    await untilWords(tester, 'Web test');
    await untilWords(tester, '1,500');
    await picture(tester, 'overview');
    for (final (page, words) in [
      ('Products', 'Shirt'),
      ('Expenses', 'Add expense'),
      ('Ledger', 'Ledger'),
      ('Events', 'Events'),
      ('Sales', 'Sale from the phone'),
    ]) {
      await goTo(tester, page);
      await untilWords(tester, words);
      await picture(tester, page.toLowerCase());
    }

    // The forms open.
    for (final (page, button) in [
      ('Expenses', 'Add expense'),
      ('Sales', 'Record sale'),
    ]) {
      await goTo(tester, page);
      await untilShown(tester, button);
      await tester.tap(find.text(button).first);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      await picture(tester, 'form-${page.toLowerCase()}');
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pump(const Duration(seconds: 1));
    }

    // Windows keeps a reminder, shows it, and forgets a cancelled one.
    final notifications = FlutterLocalNotificationsPlugin();
    Future<int> waiting() async =>
        (await notifications.pendingNotificationRequests()).length;
    await SavingsReminderService.instance.schedule(
      SavingsEntryModel(
        id: 'rent',
        eventId: 'plan',
        createdById: FirebaseAuth.instance.currentUser!.uid,
        title: 'Rent',
        amount: 5000,
        dueDate: DateTime.now().add(const Duration(days: 3)),
        reminderDaysBefore: 1,
        createdAt: DateTime.now(),
        isSynced: false,
      ),
    );
    expect(await waiting(), 1);
    await SavingsReminderService.instance.cancelAll();
    expect(await waiting(), 0);
    await notifications.zonedSchedule(
      id: 7,
      title: 'Coming up: Rent',
      body: '5,000 due tomorrow',
      scheduledDate: tz.TZDateTime.now(
        tz.local,
      ).add(const Duration(seconds: 5)),
      notificationDetails: const NotificationDetails(),
      androidScheduleMode: AndroidScheduleMode.exact,
    );
    expect(await waiting(), 1);
    await until(
      tester,
      'the reminder is shown',
      () async => await waiting() == 0,
    );
    await tester.pump(const Duration(seconds: 1));
    final shown = await notificationsShown('reminder');
    expect(shown, contains('SHOWN Reminders are on'));
    expect(shown, contains('SHOWN Coming up: Rent'));

    // The receipt and the lists in Windows' own letters.
    final fonts = await PdfFonts.ofWindows();
    expect(fonts.regular, isNotNull);
    expect(fonts.bold, isNotNull);
    final pdf = await buildReportPdf(
      const Report(
        title: 'Products',
        detail: 'Web test',
        total: '1 product',
        fileName: 'products',
        columns: [(label: 'Product', flex: 1, numeric: false)],
        rows: [
          ['سفید قمیض بڑی'],
        ],
      ),
      fonts,
    );
    toLog('report-pdf', pdf);

    // A picture goes up, comes back the same, and can be removed.
    final uid = FirebaseAuth.instance.currentUser!.uid;
    final photo = FirebaseStorage.instance.ref('users/$uid/profile_pic.jpg');
    final bytes = Uint8List.fromList(List.generate(5000, (i) => i % 256));
    await photo.putData(bytes, SettableMetadata(contentType: 'image/png'));
    final link = await photo.getDownloadURL();
    expect((await http.get(Uri.parse(link))).bodyBytes, bytes);
    await photo.delete();
    await expectLater(
      photo.getDownloadURL(),
      throwsA(isA<FirebaseException>()),
    );
    debugPrint('OK pictures work');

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
    await until(tester, 'the page knows all is saved', () async => saved());

    // Saving offline.
    await goOnline(false);
    await addSale('Offline sale');
    await addExpense('Offline tea');
    await untilWords(tester, 'Offline sale');
    await until(
      tester,
      'it says the entries are on this PC',
      () async => onThisPc.evaluate().isNotEmpty,
    );
    await goTo(tester, 'Expenses');
    await untilWords(tester, 'Offline tea');
    expect(await Cloud.sales(), isNot(contains('Offline sale')));
    expect(await Cloud.expenses(), isNot(contains('Offline tea')));
  }, skip: _run != 1);

  testWidgets('after closing: still there offline, then uploaded once', (
    tester,
  ) async {
    await startApp(connect: connect);

    // Still signed in, with nothing but what's on this PC.
    await untilWords(tester, "Couldn't refresh");
    await picture(tester, 'offline');
    await goTo(tester, 'Expenses');
    await untilWords(tester, 'Offline tea');
    await goTo(tester, 'Sales');
    await untilWords(tester, 'Offline sale');
    await untilWords(tester, 'Sale from the phone');
    await until(
      tester,
      'it says the entries are on this PC',
      () async => onThisPc.evaluate().isNotEmpty,
    );
    expect(await Cloud.sales(), isNot(contains('Offline sale')));

    await goOnline(true);
    await tester.tap(onThisPc);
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

    await until(tester, 'the page knows all is saved', () async => saved());

    // Signing out leaves nothing of the account on this PC.
    await tester.tap(find.byTooltip('Account'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Sign out'));
    await untilShown(tester, 'SIGN IN');
    await until(
      tester,
      'signed out of Firebase too', // a moment after the page changes
      () async => FirebaseAuth.instance.currentUser == null,
    );
    await until(
      tester,
      'the cache is empty',
      () async =>
          (await LocalCacheManager.queryAllRows(SaleTable.tableName)).isEmpty,
    );
    expect(CloudLoads.all.value, isEmpty);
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
    await goTo(tester, 'Sales');
    await untilWords(tester, 'Sale from the phone');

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
