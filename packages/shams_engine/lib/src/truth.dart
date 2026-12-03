import 'constants.dart';
import 'data.dart';
import 'explain.dart';
import 'models.dart';
import 'resolve.dart';
import 'simulation.dart';

// ------------------------------------------------ label consistency

/// V × Ah vs printed Wh (±5%). Returns null when no printed Wh.
Explained<bool>? labelConsistency(double v, double ah, double? printedWh) {
  if (printedWh == null || printedWh <= 0) return null;
  final calc = v * ah;
  final ok = (calc - printedWh).abs() / printedWh <= 0.05;
  return Explained(ok, 'labelConsistency', [
    ExplainLine.input('unitV', value: v, unit: 'V'),
    ExplainLine.input('unitAh', value: ah, unit: 'Ah'),
    ExplainLine.step('vTimesAh', value: calc, unit: 'Wh'),
    ExplainLine.input('printedWh', value: printedWh, unit: 'Wh'),
    const ExplainLine.constant('tolerance', value: 5, unit: '%'),
  ]);
}

// ------------------------------------------------ weight plausibility

enum WeightVerdict { plausible, tooLight }

class WeightCheck {
  final double whPerKg;
  final WeightVerdict verdict;
  final Explained<double> detail;
  const WeightCheck(this.whPerKg, this.verdict, this.detail);
}

/// implied Wh/kg = label Wh ÷ weight. Above the chemistry limit →
/// "the label claims more energy than this weight can physically hold".
WeightCheck weightPlausibility(
    {required double labelWh,
    required double weightKg,
    required Chemistry chemistry,
    Map<String, ChemistryData>? table}) {
  final cd = chemistryData(chemistry, table);
  final whkg = labelWh / weightKg;
  final verdict =
      whkg > cd.maxWhPerKg ? WeightVerdict.tooLight : WeightVerdict.plausible;
  return WeightCheck(
    whkg,
    verdict,
    Explained(whkg, 'weightCheck', [
      ExplainLine.input('labelWh', value: labelWh, unit: 'Wh'),
      ExplainLine.input('weightKg', value: weightKg, unit: 'kg'),
      ExplainLine.step('whPerKg', value: whkg, unit: 'Wh/kg'),
      ExplainLine.constant('maxWhPerKg', value: cd.maxWhPerKg, unit: 'Wh/kg'),
      ExplainLine.constant('refWhPerKg',
          text: '${cd.refWhPerKgLow.round()}–${cd.refWhPerKgHigh.round()} Wh/kg'),
    ]),
  );
}

// ------------------------------------------------ one-night battery test

enum BatteryTestOutcome { consistent, wornOrOptimistic, muchLess, inconclusive }

/// A load reading during the test (displayed AC W at a moment).
class LoadReading {
  final DateTime at;
  final double watts;
  const LoadReading(this.at, this.watts);
}

/// Suggested steady load (AC W, as displayed) so the target is reached in
/// about 7 h: ≈ bank Wh × target ÷ 7 h (battery side), × inverter eff.
double suggestedTestLoadW(double bankWh, Chemistry chem,
        {EngineConstants c = EngineConstants.defaults}) =>
    bankWh * testTarget(chem) / 7 * c.inverterEff;

double testTarget(Chemistry chem) => chem.isLithium ? 0.8 : 0.7;

/// Expected hours to reach the target at a displayed load.
double expectedTestHours(double bankWh, Chemistry chem, double displayedW,
        {EngineConstants c = EngineConstants.defaults}) =>
    bankWh * testTarget(chem) / (displayedW / c.inverterEff);

/// Time-weighted delivered battery-side Wh from load readings up to [end]:
/// Σ(W × Δt) ÷ INVERTER_EFF. Each reading holds until the next one.
double deliveredBatteryWh(List<LoadReading> readings, DateTime end,
    {EngineConstants c = EngineConstants.defaults}) {
  if (readings.isEmpty) return 0;
  final r = [...readings]..sort((a, b) => a.at.compareTo(b.at));
  var wh = 0.0;
  for (var i = 0; i < r.length; i++) {
    final t1 = i + 1 < r.length ? r[i + 1].at : end;
    final dt = t1.difference(r[i].at).inSeconds / 3600;
    if (dt > 0) wh += r[i].watts * dt;
  }
  return wh / c.inverterEff;
}

class BatteryTestResult {
  final BatteryTestOutcome outcome;
  final double ratio;
  final double deliveredWh;
  final double hours;
  final bool lowAccuracy;
  final Explained<double> detail;
  const BatteryTestResult(this.outcome, this.ratio, this.deliveredWh,
      this.hours, this.lowAccuracy, this.detail);
}

/// Evaluate a finished test.
/// - [alarmed]: low-battery alarm/cutoff happened (at [end]).
/// - target reached without alarm → consistent (ratio ≥ target).
/// - alarm before target → ratio ≈ delivered ÷ (0.9 × label Wh).
BatteryTestResult evaluateBatteryTest({
  required double labelWh,
  required Chemistry chemistry,
  required double deliveredWh,
  required double hours,
  required bool alarmed,
  bool lowAccuracyLoad = false,
  bool inconclusive = false,
  EngineConstants c = EngineConstants.defaults,
}) {
  final target = testTarget(chemistry);
  final lines = <ExplainLine>[
    ExplainLine.input('labelWh', value: labelWh, unit: 'Wh'),
    ExplainLine.step('deliveredWh', value: deliveredWh, unit: 'Wh'),
    ExplainLine.input('testHours', value: hours, unit: 'h'),
    ExplainLine.constant('testTarget', value: target * 100, unit: '%'),
    ExplainLine.constant('inverterEff', value: c.inverterEff),
    if (lowAccuracyLoad)
      const ExplainLine.assume('loadFromLabels', text: 'low accuracy'),
    const ExplainLine.constant('testAccuracy', text: '±10–15%'),
  ];
  if (inconclusive) {
    return BatteryTestResult(BatteryTestOutcome.inconclusive, double.nan,
        deliveredWh, hours, lowAccuracyLoad,
        Explained(double.nan, 'batteryTest', lines));
  }
  if (!alarmed) {
    final ratio = deliveredWh / labelWh;
    if (ratio >= target) {
      return BatteryTestResult(BatteryTestOutcome.consistent, ratio,
          deliveredWh, hours, lowAccuracyLoad,
          Explained(ratio, 'batteryTestConsistent', lines));
    }
    // Stopped early without alarm — can't conclude.
    return BatteryTestResult(BatteryTestOutcome.inconclusive, ratio,
        deliveredWh, hours, lowAccuracyLoad,
        Explained(ratio, 'batteryTest', lines));
  }
  final ratio = deliveredWh / (c.alarmDischargeFraction * labelWh);
  lines.add(ExplainLine.assume('alarmAt',
      value: c.alarmDischargeFraction * 100, unit: '%'));
  final outcome = ratio < 0.6
      ? BatteryTestOutcome.muchLess
      : ratio < target
          ? BatteryTestOutcome.wornOrOptimistic
          : BatteryTestOutcome.consistent;
  return BatteryTestResult(outcome, ratio, deliveredWh, hours, lowAccuracyLoad,
      Explained(ratio, 'batteryTestAlarm', lines));
}

// ------------------------------------------------ noon panel check

enum PanelCheckVerdict { ok, low, lowAfterCleaning, notValid }

class PanelCheckResult {
  final double predictedW;
  final double ratio;
  final PanelCheckVerdict verdict;
  final Explained<double> detail;
  const PanelCheckResult(this.predictedW, this.ratio, this.verdict, this.detail);
}

/// Noon check: between 11:00 and 14:00, clear sky, battery not full.
PanelCheckResult noonPanelCheck({
  required ResolvedSystem sys,
  required double actualW,
  required double gti,
  required double airC,
  required DateTime at,
  required bool gtiIncludesFacing,
  double cleanliness = 1.0,
  bool cleanedRecently = false,
}) {
  final valid = at.hour >= 11 && at.hour < 14;
  final predicted = pvPowerW(sys,
      HourWeather(time: at, gti: gti, airC: airC),
      dustFactor: 1.0,
      cleanliness: cleanliness,
      gtiIncludesFacing: gtiIncludesFacing);
  final ratio = predicted <= 0 ? 0.0 : actualW / predicted;
  final verdict = !valid
      ? PanelCheckVerdict.notValid
      : ratio >= 0.7
          ? PanelCheckVerdict.ok
          : cleanedRecently
              ? PanelCheckVerdict.lowAfterCleaning
              : PanelCheckVerdict.low;
  return PanelCheckResult(
    predicted,
    ratio,
    verdict,
    Explained(ratio, 'panelCheck', [
      ExplainLine.input('actualPvW', value: actualW, unit: 'W'),
      ExplainLine.input('gtiNow', value: gti, unit: 'W/m²'),
      ExplainLine.input('airTemp', value: airC, unit: '°C'),
      ExplainLine.step('predictedPvW', value: predicted, unit: 'W'),
      const ExplainLine.constant('lowRatio', value: 0.7),
      ...sys.lines,
    ]),
  );
}
