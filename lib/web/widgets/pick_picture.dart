import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';

/// Lets the user choose a picture, no larger than [maxSide]. Null when they
/// close the window.
Future<({Uint8List bytes, String type})?> pickPicture(double maxSide) async {
  final picked = await ImagePicker().pickImage(
    source: ImageSource.gallery,
    maxWidth: maxSide,
    maxHeight: maxSide,
    imageQuality: 80,
  );
  if (picked == null) return null;
  final bytes = await picked.readAsBytes();
  if (kIsWeb) return (bytes: bytes, type: picked.mimeType ?? 'image/jpeg');
  // On Windows the picker ignores the size asked for.
  return (bytes: await shrinkPicture(bytes, maxSide), type: 'image/png');
}

/// [picture] as a PNG, made smaller when it's larger than [maxSide].
@visibleForTesting
Future<Uint8List> shrinkPicture(Uint8List picture, double maxSide) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(picture);
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (width, height) {
      final scale = min(1.0, maxSide / max(width, height));
      return ui.TargetImageSize(
        width: max(1, (width * scale).round()),
        height: max(1, (height * scale).round()),
      );
    },
  );
  final image = (await codec.getNextFrame()).image;
  try {
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    return png!.buffer.asUint8List();
  } finally {
    image.dispose();
    codec.dispose();
  }
}
