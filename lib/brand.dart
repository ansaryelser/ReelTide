import 'package:flutter/material.dart';

/// The same vector artwork is used by the shell and the Windows icon generator.
class TideMark extends CustomPainter {
  const TideMark();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 128, size.height / 128);
    const bounds = Rect.fromLTWH(0, 0, 128, 128);
    final rounded = RRect.fromRectAndRadius(bounds, const Radius.circular(32));
    canvas.clipRRect(rounded);
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xff348aff), Color(0xff2659e8), Color(0xff142d9c)],
          stops: [0, .53, 1],
        ).createShader(bounds),
    );

    final play = Path()
      ..moveTo(36, 34)
      ..quadraticBezierTo(36, 21, 48, 27)
      ..lineTo(98, 55)
      ..quadraticBezierTo(108, 61, 98, 68)
      ..lineTo(47, 98)
      ..quadraticBezierTo(36, 104, 36, 91)
      ..close();
    canvas.drawPath(play, Paint()..color = Colors.white);

    final water = Path()
      ..moveTo(-4, 70)
      ..cubicTo(17, 68, 27, 81, 52, 81)
      ..cubicTo(85, 81, 93, 54, 132, 56)
      ..lineTo(132, 130)
      ..lineTo(-4, 130)
      ..close();
    canvas.drawPath(
      water,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xff44dced), Color(0xff42ead5)],
        ).createShader(bounds),
    );
    final tide = Path()
      ..moveTo(-3, 81)
      ..cubicTo(23, 80, 29, 97, 62, 90)
      ..cubicTo(91, 84, 101, 67, 132, 72)
      ..lineTo(132, 130)
      ..lineTo(-3, 130)
      ..close();
    canvas.drawPath(
      tide,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xff0babe5), Color(0xff1b58df)],
        ).createShader(bounds),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(TideMark oldDelegate) => false;
}
