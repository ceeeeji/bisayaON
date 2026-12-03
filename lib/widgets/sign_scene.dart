import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// An illustrated sign with selectable, authored examples on the landing page.
class SignScene extends StatelessWidget {
  const SignScene({super.key, required this.words});
  final String words;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: CustomPaint(
        painter: const _CoastPainter(),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 64, horizontal: 30),
          child: Center(
            child: Container(
              constraints: const BoxConstraints(maxWidth: 340),
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF4CF),
                border: Border.all(color: const Color(0xFF214A40), width: 3),
                borderRadius: BorderRadius.circular(8),
                boxShadow: const [BoxShadow(color: Color(0xFF315C4F), offset: Offset(4, 5))],
              ),
              child: Text(words, textAlign: TextAlign.center,
                style: AppTheme.documentTextStyle.copyWith(
                  color: const Color(0xFF183F39), fontSize: 27, height: 1.16,
                  fontWeight: FontWeight.w800, letterSpacing: 1,
                )),
            ),
          ),
        ),
      ),
    );
  }
}

class _CoastPainter extends CustomPainter {
  const _CoastPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 480, size.height / 250);
    final brush = Paint();
    void shape(Path path, int color) {
      canvas.drawPath(path, brush..color = Color(color));
    }

    canvas.drawRect(const Rect.fromLTWH(0, 0, 480, 250), brush..color = const Color(0xFFB6DFD1));
    canvas.drawCircle(const Offset(371, 52), 31, brush..color = const Color(0xFFFFD397));
    shape(Path()..moveTo(0, 105)..quadraticBezierTo(50, 52, 127, 109)
      ..quadraticBezierTo(156, 120, 204, 96)..quadraticBezierTo(285, 52, 374, 124)
      ..lineTo(480, 96)..lineTo(480, 168)..lineTo(0, 168)..close(), 0xFF74AF99);
    shape(Path()..moveTo(0, 91)..quadraticBezierTo(71, 89, 135, 142)
      ..quadraticBezierTo(170, 163, 233, 163)..lineTo(0, 169)..close(), 0xFF368273);
    canvas.drawRect(const Rect.fromLTWH(0, 164, 480, 86), brush..color = const Color(0xFF74C4B4));
    for (var row = 0; row < 4; row++) {
      for (var col = 0; col < 8; col++) {
        final x = col * 70.0 + (row.isOdd ? 30 : 0);
        final y = 171.0 + row * 12;
        canvas.drawLine(Offset(x, y), Offset(x + 24, y), brush..color = const Color(0xFFB4E3CD)..strokeWidth = 2);
      }
    }
    shape(Path()..moveTo(0, 201)..quadraticBezierTo(92, 181, 201, 218)
      ..quadraticBezierTo(315, 244, 480, 188)..lineTo(480, 250)..lineTo(0, 250)..close(), 0xFF235D52);
    canvas.drawRect(const Rect.fromLTWH(234, 128, 12, 108), brush..color = const Color(0xFF214A40));
    // Leaning palm and tapered fronds frame the sign.
    canvas.save();
    canvas.translate(46, 88);
    shape(Path()..moveTo(-20, 132)..quadraticBezierTo(2, 52, 0, 0)
      ..quadraticBezierTo(13, 57, -9, 132)..close(), 0xFF194F47);
    for (final angle in [-3.1, -2.55, -1.95, -1.08, -0.47, 0.1]) {
      canvas.save();
      canvas.rotate(angle + math.pi / 8);
      shape(Path()..moveTo(0, 0)..quadraticBezierTo(31, -20, 62, 4)
        ..quadraticBezierTo(29, -5, 0, 0)..close(), 0xFF194F47);
      canvas.restore();
    }
    canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CoastPainter oldDelegate) => false;
}
