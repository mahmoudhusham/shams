import 'package:flutter/material.dart';
import 'package:shams_engine/shams_engine.dart';

import '../l10n/s.dart';
import 'theme.dart';

/// Battery level from sunset to sunrise. Single series: no legend (the card
/// title names it). Hairline solid grid, 2 px line, 10 % area wash, reserve
/// floor as a labelled hairline, "runs out" marker with a ringed dot. Drag or
/// tap to read any hour. Time flows with the reading direction.
class BatteryChart extends StatefulWidget {
  final List<NightPoint> points;
  final double floorPct;
  final DateTime? runsOutAt;
  const BatteryChart({super.key, required this.points, required this.floorPct, this.runsOutAt});

  @override
  State<BatteryChart> createState() => _BatteryChartState();
}

class _BatteryChartState extends State<BatteryChart> {
  int? _hover;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final pts = widget.points;
    if (pts.length < 2) return const SizedBox.shrink();
    final summary = s.t('chart.summary', {
      'start': s.n(pts.first.socPct),
      'end': s.n(pts.last.socPct),
      'out': widget.runsOutAt == null ? s.t('chart.noOut') : s.time(widget.runsOutAt!),
    });
    return Semantics(
      label: s.t('chart.title'),
      value: summary,
      child: LayoutBuilder(builder: (context, box) {
        const h = 180.0;
        final w = box.maxWidth;
        int idxAt(double dx) {
          final x = rtl ? w - dx : dx;
          final f = ((x - _ChartPainter.padX) / (w - 2 * _ChartPainter.padX)).clamp(0.0, 1.0);
          return (f * (pts.length - 1)).round();
        }

        final hv = _hover;
        return GestureDetector(
          onHorizontalDragUpdate: (d) => setState(() => _hover = idxAt(d.localPosition.dx)),
          onHorizontalDragEnd: (_) => setState(() => _hover = null),
          onTapDown: (d) => setState(() => _hover = idxAt(d.localPosition.dx)),
          onTapUp: (_) => Future.delayed(const Duration(seconds: 2), () {
            if (mounted) setState(() => _hover = null);
          }),
          child: Stack(clipBehavior: Clip.none, children: [
            ExcludeSemantics(
              child: CustomPaint(
                size: Size(w, h),
                painter: _ChartPainter(
                  pts: pts,
                  floor: widget.floorPct,
                  runsOut: widget.runsOutAt,
                  rtl: rtl,
                  c: c,
                  hover: hv,
                  label: (t) => s.time(t),
                  floorLabel: s.t('chart.reserve'),
                  outLabel: widget.runsOutAt == null ? null : s.t('chart.out', {'t': s.time(widget.runsOutAt!)}),
                  textStyle: context.tt.bodySmall!.copyWith(color: c.textMuted),
                  strongStyle: context.tt.labelMedium!.copyWith(color: c.text, fontWeight: FontWeight.w700),
                ),
              ),
            ),
            if (hv != null)
              PositionedDirectional(
                top: 0,
                start: 0,
                end: 0,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: c.surfaceRaised,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: c.border),
                    ),
                    child: Text(
                      '${s.time(pts[hv].time)} · ${s.n(pts[hv].socPct)}%',
                      style: context.tt.labelMedium,
                    ),
                  ),
                ),
              ),
          ]),
        );
      }),
    );
  }
}

class _ChartPainter extends CustomPainter {
  static const padX = 8.0;
  static const padTop = 34.0;
  static const padBottom = 26.0;
  final List<NightPoint> pts;
  final double floor;
  final DateTime? runsOut;
  final bool rtl;
  final ShamsColors c;
  final int? hover;
  final String Function(DateTime) label;
  final String floorLabel;
  final String? outLabel;
  final TextStyle textStyle, strongStyle;

  _ChartPainter({
    required this.pts,
    required this.floor,
    required this.runsOut,
    required this.rtl,
    required this.c,
    required this.hover,
    required this.label,
    required this.floorLabel,
    required this.outLabel,
    required this.textStyle,
    required this.strongStyle,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final t0 = pts.first.time.millisecondsSinceEpoch.toDouble();
    final t1 = pts.last.time.millisecondsSinceEpoch.toDouble();
    final plotW = size.width - 2 * padX;
    final plotH = size.height - padTop - padBottom;
    double xT(DateTime t) {
      final f = (t.millisecondsSinceEpoch - t0) / (t1 - t0);
      final x = padX + f * plotW;
      return rtl ? size.width - x : x;
    }

    double y(double pct) => padTop + (1 - pct.clamp(0, 100) / 100) * plotH;

    // Grid: 0 / 50 / 100 % hairlines, solid, recessive.
    final grid = Paint()
      ..color = c.border
      ..strokeWidth = 1;
    for (final p in [0.0, 50.0, 100.0]) {
      canvas.drawLine(Offset(padX, y(p)), Offset(size.width - padX, y(p)), grid);
    }
    _text(canvas, '100%', Offset(rtl ? size.width - padX : padX, y(100) - 2), textStyle, alignEnd: rtl, above: true);

    // Reserve floor (battery "empty" for planning).
    final floorPaint = Paint()
      ..color = c.stop
      ..strokeWidth = 1;
    canvas.drawLine(Offset(padX, y(floor)), Offset(size.width - padX, y(floor)), floorPaint);
    _text(canvas, floorLabel, Offset(rtl ? padX : size.width - padX, y(floor) - 2), textStyle,
        alignEnd: !rtl, above: true);

    // Area + line.
    final line = Path();
    final area = Path();
    for (var i = 0; i < pts.length; i++) {
      final o = Offset(xT(pts[i].time), y(pts[i].socPct));
      if (i == 0) {
        line.moveTo(o.dx, o.dy);
        area.moveTo(o.dx, y(0));
        area.lineTo(o.dx, o.dy);
      } else {
        line.lineTo(o.dx, o.dy);
        area.lineTo(o.dx, o.dy);
      }
    }
    area.lineTo(xT(pts.last.time), y(0));
    area.close();
    canvas.drawPath(area, Paint()..color = c.chartFill);
    canvas.drawPath(
        line,
        Paint()
          ..color = c.chartLine
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round);

    // Runs-out marker.
    if (runsOut != null) {
      final x = xT(runsOut!);
      canvas.drawLine(Offset(x, padTop - 4), Offset(x, y(0)),
          Paint()
            ..color = c.text.withValues(alpha: 0.6)
            ..strokeWidth = 1);
      _dot(canvas, Offset(x, y(floor)), c.stop);
      if (outLabel != null) {
        final nearStart = rtl ? x > size.width * 0.6 : x < size.width * 0.4;
        _text(canvas, outLabel!, Offset(x + (nearStart == rtl ? -6 : 6), padTop - 6), strongStyle,
            alignEnd: nearStart == rtl, above: true);
      }
    }

    // End dot.
    _dot(canvas, Offset(xT(pts.last.time), y(pts.last.socPct)), c.chartLine);

    // Hover crosshair.
    if (hover != null) {
      final p = pts[hover!];
      final x = xT(p.time);
      canvas.drawLine(Offset(x, padTop), Offset(x, y(0)),
          Paint()
            ..color = c.textMuted
            ..strokeWidth = 1);
      _dot(canvas, Offset(x, y(p.socPct)), c.chartLine);
    }

    // Time axis: sunset, midnight-ish middle, sunrise.
    final ticks = <DateTime>[pts.first.time, pts[pts.length ~/ 2].time, pts.last.time];
    for (var i = 0; i < ticks.length; i++) {
      final x = xT(ticks[i]);
      final first = i == 0, last = i == ticks.length - 1;
      _text(canvas, label(ticks[i]), Offset(x, size.height - padBottom + 6), textStyle,
          alignEnd: (last && !rtl) || (first && rtl), center: !first && !last);
    }
  }

  void _dot(Canvas canvas, Offset o, Color color) {
    canvas.drawCircle(o, 6, Paint()..color = c.surface);
    canvas.drawCircle(o, 4.5, Paint()..color = color);
  }

  void _text(Canvas canvas, String t, Offset at, TextStyle st,
      {bool alignEnd = false, bool center = false, bool above = false}) {
    final tp = TextPainter(
        text: TextSpan(text: t, style: st), textDirection: rtl ? TextDirection.rtl : TextDirection.ltr)
      ..layout();
    var dx = at.dx;
    if (center) {
      dx -= tp.width / 2;
    } else if (alignEnd) {
      dx -= tp.width;
    }
    final dy = above ? at.dy - tp.height : at.dy;
    tp.paint(canvas, Offset(dx, dy));
  }

  @override
  bool shouldRepaint(_ChartPainter o) =>
      o.pts != pts || o.hover != hover || o.c != c || o.runsOut != runsOut || o.rtl != rtl;
}
