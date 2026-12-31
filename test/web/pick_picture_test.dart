import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:digital_munshi/web/widgets/pick_picture.dart';
import 'package:flutter_test/flutter_test.dart';

Future<Uint8List> _picture(int width, int height) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(const ui.Color(0xFF336699), ui.BlendMode.src);
  final image = await recorder.endRecording().toImage(width, height);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  return png!.buffer.asUint8List();
}

void main() {
  testWidgets('large pictures get smaller, small ones stay', (tester) async {
    await tester.runAsync(() async {
      for (final (from, to) in [
        ((2000, 1000), (600, 300)),
        ((1000, 2000), (300, 600)),
        ((200, 100), (200, 100)),
      ]) {
        final bytes = await shrinkPicture(
          await _picture(from.$1, from.$2),
          600,
        );
        final codec = await ui.instantiateImageCodec(bytes);
        final image = (await codec.getNextFrame()).image;
        expect((image.width, image.height), to);
      }
    });
  });
}
