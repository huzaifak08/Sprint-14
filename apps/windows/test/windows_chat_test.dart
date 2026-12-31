import 'dart:io';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:digital_munshi/cache/chat/chat_store.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi_windows/chat/windows_chat.dart';
import 'package:digital_munshi_windows/chat/windows_image_compress.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2026, 12, 31, 12);

  ChatArrival message(
    String id, {
    String chat = 'c1',
    String from = 'sara',
    String type = ChatMessageType.text,
    int minutesAgo = 0,
  }) => (
    chatId: chat,
    message: ChatMessage.fromMap(id, {
      'senderId': from,
      'type': type,
      'text': id,
      'sentAt': Timestamp.fromDate(now.subtract(Duration(minutes: minutesAgo))),
    }),
  );

  List<String> announced(
    List<ChatArrival> arrivals, {
    Set<String> quiet = const {},
  }) => [
    for (final a in WindowsChat.worthAnnouncing(
      arrivals,
      me: 'ali',
      now: now,
      quiet: quiet,
    ))
      a.message.id,
  ];

  test('announces the newest new message of each chat', () {
    expect(
      announced([
        message('b', minutesAgo: 1),
        message('a', minutesAgo: 2),
        message('other', chat: 'c2'),
      ]),
      ['b', 'other'],
    );
  });

  test('not my own, old, or system messages, nor quiet chats', () {
    expect(
      announced([
        message('mine', from: 'ali'),
        message('old', minutesAgo: 11),
        message('system', type: ChatMessageType.system),
      ]),
      isEmpty,
    );
    expect(announced([message('a')], quiet: {'c1'}), isEmpty);
  });

  testWidgets('photos: smaller, upright and without hidden data', (
    tester,
  ) async {
    await tester.runAsync(() async {
      // Lying down in the file, with a note to turn it; red on its left.
      final photo = img.Image(width: 400, height: 200);
      img.fill(photo, color: img.ColorRgb8(0, 0, 255));
      img.fillRect(
        photo,
        x1: 0,
        y1: 0,
        x2: 100,
        y2: 200,
        color: img.ColorRgb8(255, 0, 0),
      );
      photo.exif.imageIfd.orientation = 6;
      photo.exif.imageIfd['Make'] = 'SecretPhone';
      final file = File('${Directory.systemTemp.createTempSync().path}/p.jpg')
        ..writeAsBytesSync(img.encodeJpg(photo));

      Future<img.Image> shrunk(int side) async {
        final bytes = await WindowsImageCompress().compressWithFile(
          file.path,
          minWidth: side,
          minHeight: side,
          quality: 90,
        );
        expect(String.fromCharCodes(bytes!), isNot(contains('SecretPhone')));
        return img.decodeJpg(bytes)!;
      }

      final small = await shrunk(100);
      expect((small.width, small.height), (100, 200));
      final top = small.getPixel(50, 10);
      final bottom = small.getPixel(50, 190);
      expect((top.r > 200, top.b < 60), (true, true));
      expect((bottom.r < 60, bottom.b > 200), (true, true));
      // Never bigger than it was.
      final same = await shrunk(1280);
      expect((same.width, same.height), (200, 400));
    });
  });

  testWidgets('see-through pictures get a white background', (tester) async {
    await tester.runAsync(() async {
      final clear = img.Image(width: 20, height: 20, numChannels: 4);
      final jpeg = await WindowsImageCompress().compressWithList(
        Uint8List.fromList(img.encodePng(clear)),
      );
      expect(img.decodeJpg(jpeg)!.getPixel(5, 5).r, greaterThan(250));
    });
  });
}
