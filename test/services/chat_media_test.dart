import 'dart:io';
import 'dart:typed_data';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/services/chat_media.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';

const _chat = 'a_b';

ChatMediaRef _photo(String id, {DateTime? expireAt}) => ChatMediaRef(
  chatId: _chat,
  messageId: id,
  kind: ChatMediaKind.photo,
  path: 'chats/$_chat/$id',
  name: ChatMediaRef.photoName,
  expireAt: expireAt,
);

void main() {
  late Directory base;
  late ChatMedia media;
  late List<String> fetched;
  Object? failWith;

  ChatMedia make() => ChatMedia(
    base: () async => base,
    fetcher: (path, target, onProgress, onStart) async {
      fetched.add(path);
      if (failWith != null) throw failWith!;
      onProgress(0.5);
      await target.writeAsBytes([1, 2, 3, 4]);
    },
  );

  setUp(() async {
    base = await Directory.systemTemp.createTemp('chat_media_test');
    fetched = [];
    failWith = null;
    media = make();
    await media.bind('a');
  });

  tearDown(() async {
    media.unbind();
    if (await base.exists()) await base.delete(recursive: true);
  });

  test('downloads once, into chat_media/<uid>/<chat>/<message>', () async {
    final ref = _photo('m1');
    expect(media.stateOf(ref).value, ChatMediaState.missing);
    final file = await media.fetch(ref);
    expect(
      file.path.replaceAll('\\', '/'),
      endsWith('chat_media/a/$_chat/m1/photo.jpg'),
    );
    expect(await file.readAsBytes(), [1, 2, 3, 4]);
    expect(media.stateOf(ref).value.file?.path, file.path);
    await media.fetch(ref);
    expect(fetched, ['chats/$_chat/m1']);
  });

  test('gone from the server: never fetched, or found out once', () async {
    final expired = _photo('old', expireAt: DateTime(2000));
    await expectLater(media.fetch(expired), throwsA(isA<ChatMediaGone>()));
    expect(fetched, isEmpty);
    expect(media.stateOf(expired).value.gone, isTrue);

    failWith = FirebaseException(
      plugin: 'firebase_storage',
      code: 'object-not-found',
    );
    final missing = _photo('m2');
    await expectLater(media.fetch(missing), throwsA(isA<ChatMediaGone>()));
    await expectLater(media.fetch(missing), throwsA(isA<ChatMediaGone>()));
    expect(fetched, ['chats/$_chat/m2']);
    expect(media.stateOf(missing).value.gone, isTrue);
  });

  test('a failed download can be tried again', () async {
    failWith = FirebaseException(plugin: 'firebase_storage', code: 'unknown');
    final ref = _photo('m3');
    await expectLater(media.fetch(ref), throwsA(isA<FirebaseException>()));
    expect(media.stateOf(ref).value, ChatMediaState.missing);
    failWith = null;
    await media.fetch(ref);
    expect(media.stateOf(ref).value.isReady, isTrue);
  });

  test('my sent copy is kept and found again after signing back in', () async {
    await media.keep(
      chatId: _chat,
      messageId: 's1',
      name: ChatMediaRef.photoName,
      bytes: Uint8List.fromList([9, 9]),
    );
    expect(media.fileOf('s1'), isNotNull);
    expect(await media.usage(), {_chat: 2});

    media.unbind();
    expect(media.fileOf('s1'), isNull);
    media = make();
    await media.bind('a');
    expect(media.fileOf('s1'), isNotNull);
    await media.fetch(_photo('s1'));
    expect(fetched, isEmpty);

    // Another account sees none of it.
    media.unbind();
    await media.bind('other');
    expect(media.fileOf('s1'), isNull);
  });

  test('removing messages or a chat deletes their files only', () async {
    await media.fetch(_photo('m1'));
    await media.fetch(_photo('m2'));
    await media.keep(
      chatId: 'a_c',
      messageId: 'c1',
      name: ChatMediaRef.photoName,
      bytes: Uint8List.fromList([1]),
    );
    final m1 = media.fileOf('m1')!;
    await media.remove(_chat, ['m1']);
    expect(await m1.exists(), isFalse);
    expect(media.fileOf('m1'), isNull);
    expect(media.fileOf('m2'), isNotNull);

    await media.removeChat(_chat);
    expect(media.fileOf('m2'), isNull);
    expect(await media.usage(), {'a_c': 1});
  });

  test('document names are made safe', () {
    expect(ChatMediaRef.safeName('a/b:c?.pdf'), 'a_b_c_.pdf');
    expect(ChatMediaRef.safeName('..'), 'document');
    final m = ChatMessage.fromMap('d1', {
      'senderId': 'b',
      'type': ChatMessageType.file,
      'file': {'path': 'chats/x/d1', 'url': '', 'name': 'r/1.pdf', 'size': 3},
    });
    final ref = ChatMediaRef.of('x', m)!;
    expect(ref.kind, ChatMediaKind.document);
    expect(ref.name, 'r_1.pdf');
  });
}
