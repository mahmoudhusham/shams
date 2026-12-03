import 'dart:math' as math;

import 'models.dart';

/// Per-household PV correction factor from daily logs (actual / simulated).
///
/// Mirrors the model trained in `ml/`: robust median ratio with a seasonal
/// term and the day's dust anomaly as a feature. The global prior (from the
/// ML registry, bundled as data/correction_prior.json) is used until the
/// household has enough logs, then blended toward the household median.
class CorrectionPrior {
  final double intercept;
  final double seasonalCos; // × cos(2π·doy/365)
  final double seasonalSin;
  final double dustCoef; // × ΔAOD (refines the global dust slope)
  const CorrectionPrior(
      {this.intercept = 1.0,
      this.seasonalCos = 0,
      this.seasonalSin = 0,
      this.dustCoef = 0});

  factory CorrectionPrior.fromJson(Map<String, dynamic> j) => CorrectionPrior(
        intercept: (j['intercept'] as num?)?.toDouble() ?? 1,
        seasonalCos: (j['seasonal_cos'] as num?)?.toDouble() ?? 0,
        seasonalSin: (j['seasonal_sin'] as num?)?.toDouble() ?? 0,
        dustCoef: (j['dust_coef'] as num?)?.toDouble() ?? 0,
      );

  double predict(DateTime d, double deltaAod) {
    final doy = d.difference(DateTime(d.year)).inDays + 1;
    final a = 2 * math.pi * doy / 365;
    return intercept +
        seasonalCos * math.cos(a) +
        seasonalSin * math.sin(a) +
        dustCoef * (deltaAod > 0 ? deltaAod : 0);
  }
}

double median(List<double> xs) {
  if (xs.isEmpty) return double.nan;
  final s = [...xs]..sort();
  final m = s.length ~/ 2;
  return s.length.isOdd ? s[m] : (s[m - 1] + s[m]) / 2;
}

/// Household correction factor in [0.5, 1.3].
double householdCorrection(List<DailyLog> logs,
    {CorrectionPrior prior = const CorrectionPrior(), DateTime? on, int minLogs = 5}) {
  final day = on ?? DateTime.now();
  final p = prior.predict(day, 0);
  final valid = logs.where((l) => l.predictedKWh > 0.2 && l.actualKWh >= 0).toList();
  if (valid.isEmpty) return p.clamp(0.5, 1.3).toDouble();
  final ratios = [
    for (final l in valid) l.ratio / (prior.predict(l.date, l.deltaAod) / p)
  ];
  final med = median(ratios);
  // Shrink toward the prior with few logs.
  final w = valid.length / (valid.length + minLogs);
  return (w * med + (1 - w) * p).clamp(0.5, 1.3).toDouble();
}

/// Drift: the 7-day median ratio dropped sharply (> [drop]) compared with
/// the previous 21 days → prompt "clean your panels?".
bool driftDetected(List<DailyLog> logs, {double drop = 0.15}) {
  if (logs.length < 10) return false;
  final s = [...logs]..sort((a, b) => a.date.compareTo(b.date));
  final last = s.last.date;
  final recent = s
      .where((l) => last.difference(l.date).inDays < 7)
      .map((l) => l.ratio)
      .toList();
  final before = s
      .where((l) {
        final d = last.difference(l.date).inDays;
        return d >= 7 && d < 28;
      })
      .map((l) => l.ratio)
      .toList();
  if (recent.length < 3 || before.length < 5) return false;
  final mb = median(before);
  return mb > 0 && (mb - median(recent)) / mb > drop;
}
