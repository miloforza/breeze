import 'package:flutter/material.dart';
import 'package:qr/qr.dart';

/// A QR code, always dark on white with a quiet margin so any camera reads it
/// in every Breeze theme.
class BreezeQrCode extends StatelessWidget {
  final String data, label;
  final double size;

  const BreezeQrCode({
    super.key,
    required this.data,
    required this.label,
    this.size = 176,
  });

  @override
  Widget build(BuildContext context) {
    final image = QrImage(
      QrCode.fromData(data: data, errorCorrectLevel: QrErrorCorrectLevel.M),
    );
    return Semantics(
      image: true,
      label: label,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: CustomPaint(size: Size.square(size), painter: _QrPainter(image)),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  final QrImage image;
  const _QrPainter(this.image);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final cell = size.width / (image.moduleCount + 8);
    final dark = Path();
    for (var y = 0; y < image.moduleCount; y++) {
      for (var x = 0; x < image.moduleCount; x++) {
        if (image.isDark(y, x)) {
          dark.addRect(
            Rect.fromLTWH((x + 4) * cell, (y + 4) * cell, cell, cell),
          );
        }
      }
    }
    // One path without antialiasing leaves no hairlines between modules.
    canvas.drawPath(
      dark,
      Paint()
        ..color = const Color(0xFF101A27)
        ..isAntiAlias = false,
    );
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.image != image;
}
