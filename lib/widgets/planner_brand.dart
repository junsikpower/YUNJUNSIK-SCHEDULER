import 'package:flutter/material.dart';

class PlannerBrand extends StatelessWidget {
  final double size;
  const PlannerBrand({super.key, this.size = 56});
  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: const PlannerMark());
}

class PlannerMark extends CustomPainter {
  const PlannerMark();
  @override
  void paint(Canvas c, Size size) {
    c.save();
    c.scale(size.width / 100, size.height / 100);
    final shape = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(15, 18, 70, 70),
          const Radius.circular(16),
        ),
      );
    c.drawShadow(shape, const Color(0xFF395D96), 7, true);
    void box(Rect r, double radius, Color color) => c.drawRRect(
      RRect.fromRectAndRadius(r, Radius.circular(radius)),
      Paint()..color = color,
    );
    box(const Rect.fromLTWH(15, 23, 70, 68), 16, const Color(0xFF82A5D8));
    box(const Rect.fromLTWH(15, 16, 70, 70), 16, Colors.white);
    c.save();
    c.clipRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(15, 16, 70, 70),
        const Radius.circular(16),
      ),
    );
    c.drawRect(
      const Rect.fromLTWH(15, 16, 70, 24),
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xFF89BAFF), Color(0xFF4B83E2)],
        ).createShader(const Rect.fromLTWH(15, 16, 70, 24)),
    );
    c.restore();
    for (final x in [33.0, 67.0]) {
      box(Rect.fromLTWH(x - 3, 9, 7, 22), 3.5, const Color(0xFF2E5394));
      box(Rect.fromLTWH(x - 2, 9, 3, 19), 1.5, const Color(0xFFBBD5FF));
    }
    box(const Rect.fromLTWH(27, 49, 20, 20), 6, const Color(0xFFFFE9A3));
    final check = Path()
      ..moveTo(31, 58)
      ..lineTo(36, 63)
      ..lineTo(43, 54);
    c.drawPath(
      check,
      Paint()
        ..color = const Color(0xFF8D6818)
        ..strokeWidth = 3
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    box(const Rect.fromLTWH(54, 51, 17, 5), 2.5, const Color(0xFFB6CDEE));
    box(const Rect.fromLTWH(54, 62, 13, 5), 2.5, const Color(0xFFDAE6F6));
    c.restore();
  }

  @override
  bool shouldRepaint(covariant PlannerMark oldDelegate) => false;
}
