import 'dart:math';

import 'package:flutter/material.dart';


/// 自绘的海岛标志：太阳、小岛、椰子树与海浪。无需任何图片资源。
class IslandLogo extends StatelessWidget {
  const IslandLogo({super.key, this.size = 96, this.square = false, this.dark});

  final double size;

  /// 方形（用于 iOS 图标，系统会自行加圆角）；默认圆形。
  final bool square;

  /// 强制深色 / 浅色；为空时跟随主题。
  final bool? dark;

  @override
  Widget build(BuildContext context) {
    final dark = this.dark ?? Theme.of(context).brightness == Brightness.dark;
    return CustomPaint(size: Size.square(size), painter: IslandPainter(dark: dark, phase: 0, square: square));
  }
}

class IslandPainter extends CustomPainter {
  IslandPainter({required this.dark, required this.phase, this.square = false});
  final bool dark;
  final double phase;
  final bool square;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final r = s / 2;
    final center = Offset(r, r);
    canvas.save();
    if (square) {
      canvas.clipRect(Offset.zero & size);
    } else {
      canvas.clipPath(Path()..addOval(Rect.fromCircle(center: center, radius: r)));
    }

    // 天空
    final sky = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: dark
            ? const [Color(0xFF1B2A44), Color(0xFF2E4A62)]
            : const [Color(0xFFFCE9C8), Color(0xFFBFE3DE)],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, sky);

    // 太阳 / 月亮
    final sunPaint = Paint()..color = dark ? const Color(0xFFF4E3B1) : const Color(0xFFD9A441);
    canvas.drawCircle(Offset(s * 0.72, s * 0.30), s * 0.115, sunPaint);
    if (dark) {
      canvas.drawCircle(Offset(s * 0.765, s * 0.275), s * 0.095, Paint()..color = const Color(0xFF223652));
    }

    // 小岛
    final island = Path()
      ..moveTo(s * 0.12, s * 0.70)
      ..quadraticBezierTo(s * 0.36, s * 0.50, s * 0.62, s * 0.66)
      ..quadraticBezierTo(s * 0.74, s * 0.70, s * 0.86, s * 0.70)
      ..lineTo(s * 0.86, s)
      ..lineTo(s * 0.12, s)
      ..close();
    canvas.drawPath(island, Paint()..color = dark ? const Color(0xFF2B6E62) : const Color(0xFF3C9A86));

    // 椰子树
    final trunk = Paint()
      ..color = dark ? const Color(0xFF6B5A45) : const Color(0xFF8C6E4F)
      ..strokeWidth = s * 0.028
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final trunkPath = Path()
      ..moveTo(s * 0.38, s * 0.60)
      ..quadraticBezierTo(s * 0.36, s * 0.46, s * 0.42, s * 0.34);
    canvas.drawPath(trunkPath, trunk);
    final leaf = Paint()..color = dark ? const Color(0xFF3F8F6E) : const Color(0xFF2E7D5B);
    final top = Offset(s * 0.42, s * 0.34);
    final sway = sin(phase * 2 * pi) * 0.06;
    for (final a in [-2.6, -1.9, -1.1, -0.4, 0.3]) {
      final angle = a + sway;
      final end = top + Offset(cos(angle), sin(angle)) * s * 0.17;
      final ctrl = top + Offset(cos(angle - 0.35), sin(angle - 0.35)) * s * 0.12;
      final p = Path()
        ..moveTo(top.dx, top.dy)
        ..quadraticBezierTo(ctrl.dx, ctrl.dy, end.dx, end.dy)
        ..quadraticBezierTo(
          top.dx + (end.dx - top.dx) * 0.5 + 2,
          top.dy + (end.dy - top.dy) * 0.5 + s * 0.03,
          top.dx,
          top.dy,
        );
      canvas.drawPath(p, leaf);
    }

    // 海
    final seaRect = Rect.fromLTWH(0, s * 0.70, s, s * 0.30);
    canvas.drawRect(
      seaRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? const [Color(0xFF1E5C6B), Color(0xFF123847)]
              : const [Color(0xFF5FC4B8), Color(0xFF1F6F6B)],
        ).createShader(seaRect),
    );

    // 浪花
    final wave = Paint()
      ..color = Colors.white.withValues(alpha: dark ? 0.35 : 0.7)
      ..strokeWidth = s * 0.018
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (var row = 0; row < 2; row++) {
      final y = s * (0.79 + row * 0.09);
      final shift = (phase + row * 0.5) % 1.0 * s * 0.25;
      final path = Path();
      for (var x = -s * 0.25 + shift; x < s; x += s * 0.25) {
        path.moveTo(x, y);
        path.quadraticBezierTo(x + s * 0.0625, y - s * 0.03, x + s * 0.125, y);
      }
      canvas.drawPath(path, wave);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(IslandPainter old) => old.phase != phase || old.dark != dark || old.square != square;
}
