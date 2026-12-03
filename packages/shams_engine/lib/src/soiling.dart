import 'constants.dart';
import 'explain.dart';
import 'models.dart';

class DayConditions {
  final bool dustStorm;
  final double rainMm;
  const DayConditions({this.dustStorm = false, this.rainMm = 0});
}

/// Panel cleanliness model (1.0 = clean).
///  - every day: −soilingPerDay (default 0.4%)
///  - dust-storm day: extra −stormSoilingLoss (default 15%)
///  - rain day (> 5 mm): recover half of the lost cleanliness (no soiling)
class SoilingModel {
  final EngineConstants c;

  /// Process noise per normal / storm day (Kalman).
  final double qDay;
  final double qStorm;

  /// Measurement noise of a daily-log ratio.
  final double r;
  const SoilingModel(
      {this.c = EngineConstants.defaults,
      this.qDay = 0.00005,
      this.qStorm = 0.0025,
      this.r = 0.0025});

  double stepValue(double v, DayConditions d) {
    if (d.rainMm > c.rainCleanMm) {
      return (v + (1 - v) / 2).clamp(0.3, 1.0).toDouble();
    }
    var n = v - c.soilingPerDay;
    if (d.dustStorm) n -= c.stormSoilingLoss;
    return n.clamp(0.3, 1.0).toDouble();
  }

  CleanlinessState step(CleanlinessState s, DayConditions d) {
    final v = stepValue(s.value, d);
    final p = s.variance + (d.dustStorm ? qStorm : qDay);
    return CleanlinessState(
        value: v,
        asOf: s.asOf.add(const Duration(days: 1)),
        variance: p,
        lastCleaned: s.lastCleaned);
  }

  /// Advance day by day up to [to] (date only). Unknown days → normal.
  CleanlinessState advance(CleanlinessState s, DateTime to,
      {Map<DateTime, DayConditions> conditions = const {}}) {
    var cur = s;
    final end = DateTime(to.year, to.month, to.day);
    while (DateTime(cur.asOf.year, cur.asOf.month, cur.asOf.day).isBefore(end)) {
      final next = cur.asOf.add(const Duration(days: 1));
      final key = DateTime(next.year, next.month, next.day);
      cur = step(cur, conditions[key] ?? const DayConditions());
    }
    return cur;
  }

  CleanlinessState cleaned(DateTime at) => CleanlinessState(
      value: 1.0, asOf: DateTime(at.year, at.month, at.day), variance: 0.00005,
      lastCleaned: at);

  /// 1-D Kalman measurement update from a daily log ratio. [ratio] is
  /// actual/predicted where the prediction already used [s.value]; sky dust
  /// and temperature are already inside the prediction, so the implied
  /// cleanliness is value × ratio (after dividing out the household
  /// correction factor).
  CleanlinessState measure(CleanlinessState s, double ratio,
      {double correction = 1.0}) {
    final z = (s.value * ratio / correction).clamp(0.3, 1.05).toDouble();
    final k = s.variance / (s.variance + r);
    final v = (s.value + k * (z - s.value)).clamp(0.3, 1.0).toDouble();
    return CleanlinessState(
        value: v,
        asOf: s.asOf,
        variance: (1 - k) * s.variance,
        lastCleaned: s.lastCleaned);
  }

  bool shouldPromptCleaning(double cleanliness, {bool stormJustEnded = false}) =>
      cleanliness < 0.90 || stormJustEnded;

  Explained<double> explain(CleanlinessState s) =>
      Explained(s.value, 'cleanliness', [
        ExplainLine.input('lastCleaned',
            text: s.lastCleaned?.toIso8601String().substring(0, 10) ?? '—',
            estimated: s.lastCleaned == null),
        ExplainLine.constant('soilingPerDay', value: c.soilingPerDay * 100, unit: '%'),
        ExplainLine.constant('stormSoilingLoss',
            value: c.stormSoilingLoss * 100, unit: '%'),
        ExplainLine.constant('dustStormThreshold',
            value: c.dustStormThreshold, unit: 'µg/m³'),
        ExplainLine.constant('rainCleanMm', value: c.rainCleanMm, unit: 'mm'),
      ]);
}
