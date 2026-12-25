import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

/// The middle of a picture as a small square PNG: what the account keeps. It
/// leaves out where and with what the photo was taken.
Future<Uint8List> smallAvatar(Uint8List picture, {int edge = 384}) async {
  final buffer = await ImmutableBuffer.fromUint8List(picture);
  final codec = await instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (w, h) {
      final scale = math.min(1.0, edge / math.min(w, h));
      return TargetImageSize(
        width: math.max(1, (w * scale).round()),
        height: math.max(1, (h * scale).round()),
      );
    },
  );
  final image = (await codec.getNextFrame()).image;
  final side = math.min(image.width, image.height);
  final recorder = PictureRecorder();
  Canvas(recorder).drawImage(
    image,
    Offset((side - image.width) / 2, (side - image.height) / 2),
    Paint(),
  );
  final square = await recorder.endRecording().toImage(side, side);
  final png = await square.toByteData(format: ImageByteFormat.png);
  image.dispose();
  square.dispose();
  codec.dispose();
  return png!.buffer.asUint8List();
}
