import 'dart:convert';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:video_compress/video_compress.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:digital_munshi/services/chat_sync.dart';
import 'package:digital_munshi/cache/chat/chat_store.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/providers/chat_provider/chat_provider.dart';
import 'package:digital_munshi/services/chat_file_service.dart';
import 'package:digital_munshi/services/chat_media.dart';
import 'package:digital_munshi/services/chat_photo_service.dart';
import 'package:digital_munshi/services/chat_service.dart';
import 'package:digital_munshi/services/chat_video_service.dart';
import 'package:digital_munshi/services/chat_voice_service.dart';
import 'package:digital_munshi/views/chat_views/chat_view.dart';
import 'package:digital_munshi/web/desktop_extras.dart';
import 'package:digital_munshi_windows/start/start_app.dart';

import 'app.dart';
import 'cloud.dart';

/// The chat on real Windows, with local servers and the project's real rules:
/// the owner at the PC, Sara on her phone.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('chats with someone on a phone', (tester) async {
    final owner = await Cloud.seed();
    final cloud = await ChatCloud.seed(owner);
    await cloud.saraSays('m1', 'Is the shirt in stock?');
    await startApp(
      connect: () async {
        await useLocalServers();
        await FirebaseAuth.instance.signOut(); // left from an earlier test
      },
    );
    await untilShown(tester, 'SIGN IN');
    await tester.enterText(find.byType(TextField).at(0), Cloud.email);
    await tester.enterText(find.byType(TextField).at(1), Cloud.password);
    await tester.tap(find.text('SIGN IN'));
    await untilWords(tester, 'Web test');
    // As with someone at the PC: other windows can be in front here.
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    // The menu counts it; the list beside the conversation opens it.
    await until(
      tester,
      'the menu counts the new message',
      () async => find.widgetWithText(Badge, '1').evaluate().isNotEmpty,
    );
    await goTo(tester, 'Chats');
    await untilShown(tester, 'Choose a chat');
    await untilShown(tester, 'Sara');
    await picture(tester, 'chats');
    await tester.tap(find.text('Sara'));
    await until(
      tester,
      'the conversation is open beside the list',
      () async => bubble('Is the shirt in stock?').evaluate().isNotEmpty,
    );
    await until(
      tester,
      'it counts as read',
      () async => find.byType(Badge).evaluate().isEmpty,
    );
    expect(find.byType(BackButton), findsNothing);

    // Enter sends, Shift+Enter starts a new line.
    final box = find.widgetWithText(TextField, 'Message');
    await tester.enterText(box, 'Yes, 5 left');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(find.text('Yes, 5 left'), findsOneWidget, reason: 'not sent yet');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);

    Future<Map<String, dynamic>> sent(String type) async {
      late Map<String, dynamic> message;
      await until(tester, 'the cloud has the $type', () async {
        final all = await cloud.fromOwner();
        if (all[type] case final m?) message = m;
        return all.containsKey(type);
      });
      return message;
    }

    final text = await sent('text');
    expect((text['text'] as Map)['stringValue'], startsWith('Yes, 5 left'));
    await cloud.saraSays('m2', 'Send me a photo please');
    await until(
      tester,
      'her answer appears',
      () async => bubble('Send me a photo please').evaluate().isNotEmpty,
    );

    // Everything else that can be sent.
    final service = read<ChatService>(chatServiceProvider);
    final chat = read<ChatThread?>(chatThreadProvider(cloud.chatId))!;
    final folder = await Directory.systemTemp.createTemp('chat test');
    final failures = <String>[];
    const media = 'integration_test/media';

    await ChatPhotoSender.instance.send(
      service: service,
      chat: chat,
      me: owner,
      photos: [
        (
          path: '../../assets/icon/adaptive_foreground.png',
          caption: 'This one',
        ),
      ],
      onError: failures.add,
    );
    await sent('image');

    final list = File('${folder.path}/Prices & sizes.txt')
      ..writeAsStringSync('Shirt 900');
    ChatFileSender.instance.send(
      service: service,
      chat: chat,
      me: owner,
      picks: [(path: list.path, name: 'Prices & sizes.txt', size: 9)],
      onError: failures.add,
    );
    final file = ChatMessage.fromMap('file', {
      'file': fields((await sent('file'))['file']),
    }).file!;
    // It comes back as it was.
    final back = File('${folder.path}/back.txt');
    await FirebaseStorage.instance.ref(file.path).writeToFile(back);
    expect(back.readAsStringSync(), 'Shirt 900');

    final lying = (await inspectVideo('$media/lying.mp4'.absolute))!;
    expect(lying.duration.inMilliseconds, closeTo(2000, 150));
    expect(lying.frame, isNotEmpty);
    ChatVideoSender.instance.send(
      service: service,
      chat: chat,
      me: owner,
      pick: lying,
      onError: failures.add,
    );
    final video = fields((await sent('video'))['video']);
    expect((video['width'], video['height']), (960, 540));
    expect(base64Decode(video['poster'] as String), isNotEmpty);
    // One filmed with the phone held upright stays upright.
    final upright = await VideoCompress.compressVideo(
      '$media/upright.mp4'.absolute,
    );
    expect(upright!.height, greaterThan(upright.width!));
    final frame = await VideoCompress.getByteThumbnail(upright.path!);
    toLog('upright', frame!);

    final note = await File(
      '$media/voice.m4a',
    ).copy('${folder.path}/voice.m4a');
    ChatVoiceSender.instance.send(
      service: service,
      chat: chat,
      me: owner,
      recording: VoiceRecording(note.path, const Duration(seconds: 2), const [
        20,
        60,
        90,
        40,
      ]),
      onError: failures.add,
    );
    final voice = await sent('voice');
    expect(failures, isEmpty);
    await tester.pump(const Duration(seconds: 2));
    await picture(tester, 'conversation');

    final id = (voice['id'] as Map)['stringValue'] as String;
    final message = ChatMessage.fromMap(id, {
      'senderId': owner,
      'type': 'voice',
      'voice': fields(voice['voice']),
    });
    await ChatVoicePlayer.instance.play(
      chatId: cloud.chatId,
      messageId: message.id,
      voice: message.voice!,
      media: ChatMediaRef.of(cloud.chatId, message)!,
    );
    expect(
      ChatVoicePlayer.instance.state.value.duration.inMilliseconds,
      closeTo(2000, 200),
    );

    // Away from the chat, Windows announces a new message.
    await goTo(tester, 'Sales');
    await cloud.saraSays('m3', 'Thank you');
    await until(
      tester,
      'the menu counts the last message',
      () async => find.widgetWithText(Badge, '1').evaluate().isNotEmpty,
    );
    await tester.pump(const Duration(seconds: 3));
    final store = read<ChatStore?>(chatStoreProvider)!;
    Future<void> look(String step) async {
      final latest = await store.latest(cloud.chatId, DateTime.now());
      // ignore: avoid_print
      print(
        'OK DIAG $step open=${ChatPresence.openChatId} '
        'state=${binding.lifecycleState} latest=${latest?.text}',
      );
      final list = await notificationsShown('message');
      // ignore: avoid_print
      print(
        'OK DIAG $step ${list.split('\n').where((l) => l.startsWith('SHOWN')).join(' / ')}',
      );
    }

    await look('after 3s');
    final messages = FirebaseFirestore.instance.collection(
      'chats/${cloud.chatId}/messages',
    );
    final thread = read<ChatThread?>(chatThreadProvider(cloud.chatId))!;
    final stored = await store.chat(cloud.chatId);
    // ignore: avoid_print
    print(
      'OK DIAG cursor=${stored?.cursor} synced=${stored?.synced} '
      'changedAt=${thread.changedAt?.millisecondsSinceEpoch} '
      'waiting=${(await store.unconfirmed(cloud.chatId)).map((m) => m.sent)}',
    );
    Future<void> ask(String name, Query<Map<String, dynamic>> q) async {
      final clock = Stopwatch()..start();
      try {
        final r = await q.get().timeout(const Duration(seconds: 10));
        // ignore: avoid_print
        print(
          'OK DIAG $name ${clock.elapsedMilliseconds}ms '
          'cache=${r.metadata.isFromCache} '
          '${r.docs.map((d) => '${d.id}:${(d['updatedAt'] as Timestamp?)?.millisecondsSinceEpoch}')}',
        );
      } catch (e) {
        // ignore: avoid_print
        print('OK DIAG $name $e');
      }
    }

    await ask('all', messages);
    await ask(
      'since cursor',
      messages
          .where(
            'updatedAt',
            isGreaterThanOrEqualTo: Timestamp.fromMillisecondsSinceEpoch(
              stored!.cursor,
            ),
          )
          .orderBy('updatedAt')
          .limit(100),
    );
    await ask(
      'by id',
      messages.where(FieldPath.documentId, whereIn: ['m1', 'm3']),
    );
    final sync = read<ChatSync?>(chatSyncProvider)!;
    // ignore: avoid_print
    print(
      'OK DIAG catch up: ${await sync.catchUp(cloud.chatId).then((_) => 'done').timeout(const Duration(seconds: 10), onTimeout: () => 'hangs')}',
    );
    final all = await messages
        .where(
          'updatedAt',
          isGreaterThanOrEqualTo: Timestamp.fromMillisecondsSinceEpoch(
            stored.cursor,
          ),
        )
        .orderBy('updatedAt')
        .limit(ChatSync.batch)
        .get();
    for (final d in all.docs) {
      try {
        final n = await store
            .ingest(cloud.chatId, [(id: d.id, data: d.data())])
            .timeout(const Duration(seconds: 5));
        // ignore: avoid_print
        print(
          'OK DIAG stored ${d['type']} $n waiting=${d.metadata.hasPendingWrites}',
        );
      } catch (e, st) {
        // ignore: avoid_print
        print(
          'OK DIAG stored ${d['type']} $e ${'$st'.split('\n').take(6).join(' ')}',
        );
      }
    }
    await tester.pump(const Duration(seconds: 2));
    await look('after catch up');
    final shown = await notificationsShown('message');
    expect(shown, contains('SHOWN Sara Thank you'));
    // Not the ones read while the chat was open.
    expect(shown, isNot(contains('photo please')));

    // Last, because it opens another program: a document, with a name that
    // would be a command on a command line.
    expect(await DesktopExtras.app!.openFile(list.path), isTrue);
    expect(
      File('${list.path}:Zone.Identifier').readAsStringSync(),
      contains('ZoneId=3'),
    );
    expect(
      await DesktopExtras.app!.openFile('C:/Windows/notepad.exe'),
      isFalse,
    );
    await Process.run('taskkill', ['/im', 'notepad.exe', '/f']);
  });
}

/// A message in the conversation, not in the list beside it.
Finder bubble(String text) => find.descendant(
  of: find.byType(ChatView),
  matching: find.textContaining(text, findRichText: true),
);

extension on String {
  String get absolute => File(this).absolute.path;
}
