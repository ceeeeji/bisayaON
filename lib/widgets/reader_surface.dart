import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Fine contour lines used across the public pages and workspace headings.
class ReaderSurface extends StatelessWidget {
  const ReaderSurface({
    super.key,
    required this.child,
    this.color = const Color(0xFF0C4540),
    this.radius = 22,
  });
  final Widget child;
  final Color color;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [color, Color.lerp(color, const Color(0xFF0B7665), .35)!],
          ),
        ),
        child: CustomPaint(painter: const _Contours(), child: child),
      ),
    );
  }
}

class _Contours extends CustomPainter {
  const _Contours();
  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = const Color(0x145FE5BA);
    for (var i = 0; i < 19; i++) {
      final path = Path();
      for (var j = 0; j <= 60; j++) {
        final t = j / 60;
        final x =
            size.width * (.68 + .12 * math.sin(t * 4.8 + i * .036)) +
            (i - 6) * 11;
        final y = size.height * t;
        if (j == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(path, pen);
    }
  }

  @override
  bool shouldRepaint(_Contours oldDelegate) => false;
}

Duration readerMotion(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : const Duration(milliseconds: 220);
