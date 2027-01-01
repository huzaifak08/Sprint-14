import 'dart:async';

import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/models/user_model.dart';
import 'package:digital_munshi/providers/business_provider/business_provider.dart';
import 'package:digital_munshi/models/business_model.dart';
import 'package:digital_munshi/providers/chat_provider/chat_provider.dart';
import 'package:digital_munshi/providers/user_provider/user_provider.dart';
import 'package:digital_munshi/services/chat_service.dart';
import 'package:digital_munshi/services/chat_sync.dart';
import 'package:digital_munshi/services/presence_service.dart';
import 'package:digital_munshi/views/chat_views/chat_view.dart';
import 'package:firebase_core/firebase_core.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// The chat's own list, changed by the fake service as the server would.
final _chats = StreamController<List<ChatThread>>.broadcast();

ChatThread _chat(List<String> blockedBy) => ChatThread(
  id: 'me_sara',
  members: const ['me', 'sara'],
  businessId: 'b1',
  blockedBy: blockedBy,
);

class _Service implements ChatService {
  bool online = true;
  final asked = <bool>[];

  @override
  Future<void> setBlocked(String chatId, String me, bool blocked) async {
    asked.add(blocked);
    if (!online) throw StateError('refused');
    _chats.add([
      _chat([if (blocked) me]),
    ]);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Pager implements ChatHistoryPager {
  @override
  ChatMessages? get current => const ChatMessages([]);
  @override
  Stream<ChatMessages> get stream => const Stream.empty();
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Sync implements ChatSync {
  @override
  Future<void> watch(String chatId) async {}
  @override
  ChatHistoryPager pager(String chatId, {int pageSize = 40}) => _Pager();
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Sara extends UserNotifier {
  @override
  Future<UserModel?> build(String userId) async => UserModel(
    uid: 'sara',
    name: 'Sara',
    email: 'sara@mail.com',
    password: '',
    deviceTokens: const [],
    createdAt: DateTime(2026),
    isEmailVerified: true,
    isSynced: true,
  );
}

class _Businesses extends BusinessNotifier {
  @override
  Future<List<BusinessModel>> build() async => const [];
}

void main() {
  // Some providers look up Firebase when created, even when faked here.
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
  });

  late _Service service;

  Future<void> open(WidgetTester tester, List<String> blockedBy) async {
    service = _Service();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          myUidProvider.overrideWithValue('me'),
          chatServiceProvider.overrideWithValue(service),
          chatSyncProvider.overrideWithValue(_Sync()),
          chatsProvider.overrideWith((ref) => _chats.stream),
          presenceProvider.overrideWith(
            (ref, uid) => Stream.value(
              Presence(online: true, lastActiveAt: DateTime.now()),
            ),
          ),
          userProvider('sara').overrideWith(_Sara.new),
          businessProvider.overrideWith(_Businesses.new),
        ],
        child: const MaterialApp(
          home: ChatView(chatId: 'me_sara', otherId: 'sara'),
        ),
      ),
    );
    _chats.add([_chat(blockedBy)]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.tap(what);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  final box = find.byType(TextField);
  final menu = find.byIcon(Icons.more_vert_rounded);

  testWidgets('blocks after asking, and unblocks', (tester) async {
    await open(tester, []);
    expect(box, findsOneWidget);
    expect(find.text('Online'), findsOneWidget);

    await tap(tester, menu);
    await tap(tester, find.text('Block'));
    expect(find.text('Block Sara?'), findsOneWidget);
    await tap(tester, find.text('Cancel'));
    expect(service.asked, isEmpty);

    await tap(tester, menu);
    await tap(tester, find.text('Block'));
    await tap(tester, find.widgetWithText(TextButton, 'Block'));
    expect(find.text('You blocked this person.'), findsOneWidget);
    expect(box, findsNothing);
    expect(find.text('Online'), findsNothing);
    await tap(tester, menu);
    expect(find.text('Disappearing messages'), findsNothing);
    await tap(tester, find.text('Unblock').last);

    expect(box, findsOneWidget);
    expect(service.asked, [true, false]);
  });

  testWidgets('the blocked person is told, and cannot undo it', (tester) async {
    await open(tester, ['sara']);
    expect(find.text("You can't message this person."), findsOneWidget);
    expect(box, findsNothing);
    expect(find.text('Unblock'), findsNothing);
    // They can block too.
    await tap(tester, menu);
    expect(find.text('Block'), findsOneWidget);
  });

  testWidgets('a refused block leaves the chat open', (tester) async {
    await open(tester, []);
    service.online = false;
    await tap(tester, menu);
    await tap(tester, find.text('Block'));
    await tap(tester, find.widgetWithText(TextButton, 'Block'));
    expect(box, findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 5));
  });
}
