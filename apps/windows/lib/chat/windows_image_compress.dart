import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_image_compress_platform_interface/flutter_image_compress_platform_interface.dart';
import 'package:image/image.dart' as img;

/// Shrinks chat photos on Windows, where flutter_image_compress has nothing:
/// Flutter reads and scales the picture (turned upright), and only its pixels
/// go into the JPEG, so no location or other hidden data does.
class WindowsImageCompress extends UnsupportedFlutterImageCompress {
  @override
  Future<Uint8List?> compressWithFile(
    String path, {
    int minWidth = 1920,
    int minHeight = 1080,
    int inSampleSize = 1,
    int quality = 95,
    int rotate = 0,
    bool autoCorrectionAngle = true,
    CompressFormat format = CompressFormat.jpeg,
    bool keepExif = false,
    int numberOfRetries = 5,
  }) async =>
      _shrink(await File(path).readAsBytes(), minWidth, minHeight, quality);

  @override
  Future<Uint8List> compressWithList(
    Uint8List image, {
    int minWidth = 1920,
    int minHeight = 1080,
    int quality = 95,
    int rotate = 0,
    int inSampleSize = 1,
    bool autoCorrectionAngle = true,
    CompressFormat format = CompressFormat.jpeg,
    bool keepExif = false,
  }) => _shrink(image, minWidth, minHeight, quality);

  /// As small as it gets with both sides at least this long, as on the phone;
  /// never bigger than it was.
  static Future<Uint8List> _shrink(
    Uint8List file,
    int leastWidth,
    int leastHeight,
    int quality,
  ) async {
    final codec = await ui.instantiateImageCodec(file);
    final picture = (await codec.getNextFrame()).image;
    codec.dispose();
    final scale = min(
      1.0,
      max(leastWidth / picture.width, leastHeight / picture.height),
    );
    final width = max(1, (picture.width * scale).round());
    final height = max(1, (picture.height * scale).round());

    final recorder = ui.PictureRecorder();
    final all = ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
    ui.Canvas(recorder)
      ..drawRect(all, ui.Paint()..color = const ui.Color(0xFFFFFFFF))
      ..drawImageRect(
        picture,
        ui.Rect.fromLTWH(
          0,
          0,
          picture.width.toDouble(),
          picture.height.toDouble(),
        ),
        all,
        ui.Paint()..filterQuality = ui.FilterQuality.medium,
      );
    final drawing = recorder.endRecording();
    final small = await drawing.toImage(width, height);
    final pixels = await small.toByteData();
    drawing.dispose();
    picture.dispose();
    small.dispose();
    return compute(_jpeg, (pixels!, width, height, quality));
  }

  static Uint8List _jpeg((ByteData, int, int, int) of) {
    final (pixels, width, height, quality) = of;
    return img.encodeJpg(
      img.Image.fromBytes(
        width: width,
        height: height,
        bytes: pixels.buffer,
        numChannels: 4,
      ),
      quality: quality,
    );
  }
}
