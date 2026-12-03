import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shams_engine/shams_engine.dart';

import 'theme.dart';

/// Hand-drawn vector pictures for picture choices.
class Pic extends StatelessWidget {
  final CustomPainter Function(ShamsColors c) painter;
  final double w, h;
  const Pic(this.painter, {super.key, this.w = 96, this.h = 72});
  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size(w, h), painter: painter(context.c));
}

Paint _stroke(Color c, [double w = 2.5]) => Paint()
  ..color = c
  ..style = PaintingStyle.stroke
  ..strokeWidth = w
  ..strokeJoin = StrokeJoin.round
  ..strokeCap = StrokeCap.round;
Paint _fill(Color c) => Paint()..color = c;

class BatteryPainter extends CustomPainter {
  final Chemistry chem;
  final ShamsColors c;
  BatteryPainter(this.chem, this.c);

  @override
  void paint(Canvas canvas, Size s) {
    final body = Rect.fromLTWH(s.width * 0.18, s.height * 0.22, s.width * 0.64, s.height * 0.7);
    final r = RRect.fromRectAndRadius(body, const Radius.circular(6));
    switch (chem) {
      case Chemistry.flooded:
        // Translucent plastic box with liquid line and vent caps.
        canvas.drawRRect(r, _fill(c.surfaceRaised));
        final liquid = Rect.fromLTRB(body.left, body.top + body.height * 0.35, body.right, body.bottom);
        canvas.drawRRect(
            RRect.fromRectAndCorners(liquid,
                bottomLeft: const Radius.circular(6), bottomRight: const Radius.circular(6)),
            _fill(c.sun.withValues(alpha: 0.25)));
        for (var i = 0; i < 3; i++) {
          final x = body.left + body.width * (0.25 + i * 0.25);
          canvas.drawCircle(Offset(x, body.top + 8), 4, _fill(c.textMuted));
        }
        // Tubes
        for (var i = 0; i < 5; i++) {
          final x = body.left + body.width * (0.15 + i * 0.175);
          canvas.drawLine(Offset(x, body.top + body.height * 0.45),
              Offset(x, body.bottom - 6), _stroke(c.textMuted, 1.5));
        }
        canvas.drawRRect(r, _stroke(c.text));
      case Chemistry.gel:
      case Chemistry.agm:
        canvas.drawRRect(r, _fill(const Color(0xFF15161A)));
        canvas.drawRRect(r, _stroke(c.text));
        canvas.drawLine(Offset(body.left + 8, body.top + body.height * 0.4),
            Offset(body.right - 8, body.top + body.height * 0.4), _stroke(const Color(0xFF9AA0AA), 2));
      case Chemistry.lifepo4:
        canvas.drawRRect(r, _fill(c.surfaceRaised));
        canvas.drawRRect(r, _stroke(c.text));
        final screen = Rect.fromLTWH(body.left + body.width * 0.2, body.top + body.height * 0.2,
            body.width * 0.6, body.height * 0.32);
        canvas.drawRRect(RRect.fromRectAndRadius(screen, const Radius.circular(3)), _fill(c.good.withValues(alpha: 0.35)));
        canvas.drawRRect(RRect.fromRectAndRadius(screen, const Radius.circular(3)), _stroke(c.good, 1.5));
        // Battery level bars on the screen
        for (var i = 0; i < 4; i++) {
          final x = screen.left + 5 + i * (screen.width - 10) / 4;
          canvas.drawRect(Rect.fromLTWH(x, screen.top + 5, (screen.width - 10) / 4 - 3, screen.height - 10),
              _fill(c.good));
        }
        canvas.drawCircle(Offset(body.center.dx, body.bottom - body.height * 0.2), 4, _stroke(c.text, 1.5));
      case Chemistry.unknown:
        canvas.drawRRect(r, _stroke(c.textMuted));
        final tp = TextPainter(
            text: TextSpan(text: '?', style: TextStyle(color: c.textMuted, fontSize: 30, fontWeight: FontWeight.w700)),
            textDirection: TextDirection.ltr)
          ..layout();
        tp.paint(canvas, body.center - Offset(tp.width / 2, tp.height / 2));
    }
    // Terminals (+ / −)
    if (chem != Chemistry.unknown) {
      final tw = s.width * 0.1;
      canvas.drawRect(Rect.fromLTWH(body.left + body.width * 0.12, body.top - 7, tw, 7), _fill(c.stop));
      canvas.drawRect(Rect.fromLTWH(body.right - body.width * 0.12 - tw, body.top - 7, tw, 7), _fill(c.text));
    }
  }

  @override
  bool shouldRepaint(BatteryPainter o) => o.chem != chem || o.c != c;
}

/// A panel seen from the side with its slope arrow and the direction letter.
class FacingPainter extends CustomPainter {
  final Facing facing;
  final ShamsColors c;
  FacingPainter(this.facing, this.c);

  @override
  void paint(Canvas canvas, Size s) {
    final ground = s.height * 0.86;
    canvas.drawLine(Offset(4, ground), Offset(s.width - 4, ground), _stroke(c.textMuted, 1.5));
    // Sun
    canvas.drawCircle(Offset(s.width * 0.82, s.height * 0.18), 8, _fill(c.sun));
    if (facing == Facing.flat) {
      final p = Rect.fromLTWH(s.width * 0.2, ground - 14, s.width * 0.6, 7);
      canvas.drawRect(p, _fill(c.sun.withValues(alpha: 0.5)));
      canvas.drawRect(p, _stroke(c.text, 2));
      canvas.drawLine(Offset(s.width * 0.3, ground - 7), Offset(s.width * 0.3, ground), _stroke(c.text, 2));
      canvas.drawLine(Offset(s.width * 0.7, ground - 7), Offset(s.width * 0.7, ground), _stroke(c.text, 2));
      return;
    }
    // Tilted panel: high side at left, sloping down to the right.
    final a = Offset(s.width * 0.22, ground - s.height * 0.5);
    final b = Offset(s.width * 0.72, ground - 8);
    final path = Path()
      ..moveTo(a.dx, a.dy)
      ..lineTo(b.dx, b.dy)
      ..lineTo(b.dx + 3, b.dy - 7)
      ..lineTo(a.dx + 3, a.dy - 7)
      ..close();
    canvas.drawPath(path, _fill(c.sun.withValues(alpha: 0.5)));
    canvas.drawPath(path, _stroke(c.text, 2));
    canvas.drawLine(Offset(a.dx + 4, a.dy), Offset(a.dx + 4, ground), _stroke(c.text, 2));
    // Slope arrow
    final mid = Offset((a.dx + b.dx) / 2, (a.dy + b.dy) / 2 - 16);
    final dir = Offset(b.dx - a.dx, b.dy - a.dy);
    final len = dir.distance;
    final u = dir / len;
    final tip = mid + u * 22;
    canvas.drawLine(mid - u * 18, tip, _stroke(c.good, 2.5));
    final ang = math.atan2(u.dy, u.dx);
    for (final d in [2.5, -2.5]) {
      canvas.drawLine(tip, tip - Offset(math.cos(ang + d / 3), math.sin(ang + d / 3)) * 8, _stroke(c.good, 2.5));
    }
    // Direction letter at the low end.
    final letter = switch (facing) {
      Facing.south => 'S',
      Facing.east => 'E',
      Facing.west => 'W',
      _ => '?',
    };
    final tp = TextPainter(
        text: TextSpan(text: letter, style: TextStyle(color: c.text, fontSize: 16, fontWeight: FontWeight.w800)),
        textDirection: TextDirection.ltr)
      ..layout();
    tp.paint(canvas, Offset(s.width - tp.width - 6, ground - tp.height - 4));
  }

  @override
  bool shouldRepaint(FacingPainter o) => o.facing != facing || o.c != c;
}

/// Series / parallel / both connection diagrams.
class ConnectionPainter extends CustomPainter {
  final BatteryConnection conn;
  final ShamsColors c;
  ConnectionPainter(this.conn, this.c);

  void _batt(Canvas canvas, Rect r) {
    canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(3)), _fill(c.surfaceRaised));
    canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(3)), _stroke(c.text, 1.8));
    canvas.drawRect(Rect.fromLTWH(r.left + 3, r.top - 4, 5, 4), _fill(c.stop));
    canvas.drawRect(Rect.fromLTWH(r.right - 8, r.top - 4, 5, 4), _fill(c.text));
  }

  @override
  void paint(Canvas canvas, Size s) {
    final wire = _stroke(c.sun, 2.2);
    switch (conn) {
      case BatteryConnection.series:
        final w = s.width * 0.36;
        final r1 = Rect.fromLTWH(s.width * 0.08, s.height * 0.4, w, s.height * 0.4);
        final r2 = Rect.fromLTWH(s.width * 0.56, s.height * 0.4, w, s.height * 0.4);
        _batt(canvas, r1);
        _batt(canvas, r2);
        canvas.drawLine(Offset(r1.right - 5, r1.top - 4), Offset(r1.right - 5, s.height * 0.2), wire);
        canvas.drawLine(Offset(r1.right - 5, s.height * 0.2), Offset(r2.left + 5, s.height * 0.2), wire);
        canvas.drawLine(Offset(r2.left + 5, s.height * 0.2), Offset(r2.left + 5, r2.top - 4), wire);
      case BatteryConnection.parallel:
        final w = s.width * 0.36;
        final r1 = Rect.fromLTWH(s.width * 0.08, s.height * 0.45, w, s.height * 0.38);
        final r2 = Rect.fromLTWH(s.width * 0.56, s.height * 0.45, w, s.height * 0.38);
        _batt(canvas, r1);
        _batt(canvas, r2);
        final y1 = s.height * 0.3, y2 = s.height * 0.15;
        canvas.drawLine(Offset(r1.left + 5, r1.top - 4), Offset(r1.left + 5, y1), wire);
        canvas.drawLine(Offset(r2.left + 5, r2.top - 4), Offset(r2.left + 5, y1), wire);
        canvas.drawLine(Offset(r1.left + 5, y1), Offset(r2.left + 5, y1), wire);
        final w2 = _stroke(c.textMuted, 2.2);
        canvas.drawLine(Offset(r1.right - 5, r1.top - 4), Offset(r1.right - 5, y2), w2);
        canvas.drawLine(Offset(r2.right - 5, r2.top - 4), Offset(r2.right - 5, y2), w2);
        canvas.drawLine(Offset(r1.right - 5, y2), Offset(r2.right - 5, y2), w2);
      case BatteryConnection.both:
        final w = s.width * 0.2;
        for (var row = 0; row < 2; row++) {
          for (var i = 0; i < 2; i++) {
            final r = Rect.fromLTWH(s.width * (0.12 + i * 0.28) + row * s.width * 0.08,
                s.height * (0.3 + row * 0.36), w, s.height * 0.24);
            _batt(canvas, r);
          }
        }
      case BatteryConnection.unknown:
        final tp = TextPainter(
            text: TextSpan(text: '?', style: TextStyle(color: c.textMuted, fontSize: 30, fontWeight: FontWeight.w700)),
            textDirection: TextDirection.ltr)
          ..layout();
        tp.paint(canvas, Offset(s.width / 2 - tp.width / 2, s.height / 2 - tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(ConnectionPainter o) => o.conn != conn || o.c != c;
}

/// "How many panels connected in a row?" picture.
class StringPainter extends CustomPainter {
  final int n;
  final ShamsColors c;
  StringPainter(this.n, this.c);
  @override
  void paint(Canvas canvas, Size s) {
    final k = n.clamp(1, 5);
    final w = (s.width - 16) / k - 6;
    for (var i = 0; i < k; i++) {
      final r = Rect.fromLTWH(8 + i * (w + 6), s.height * 0.3, w, s.height * 0.42);
      canvas.drawRect(r, _fill(c.sun.withValues(alpha: 0.35)));
      canvas.drawRect(r, _stroke(c.text, 1.8));
      if (i > 0) {
        canvas.drawLine(Offset(r.left - 6, s.height * 0.8), Offset(r.left, s.height * 0.8), _stroke(c.sun, 2.5));
      }
    }
  }

  @override
  bool shouldRepaint(StringPainter o) => o.n != n || o.c != c;
}
