import 'dart:math' as math;

import 'data.dart';
import 'explain.dart';
import 'models.dart';

/// Battery ageing by life-fraction accumulation.
///   temperature factor = 2^((T − 25) / halvingC)  (only above 25 °C)
///   calendar use / day = 1 / (calendarYears / tempFactor × 365)
///   cycle use / day    = equivalent cycles / (rated cycles × DoD scaling)
///   health             = 1 − 0.2 × life_used  (anchored at last test)
class AgeingModel {
  final ChemistryData chem;
  const AgeingModel(this.chem);

  factory AgeingModel.forBank(BatteryBank b,
      [Map<String, ChemistryData>? table]) {
    final base = (table ?? kDefaultChemistry)[b.chemistry.name] ??
        kDefaultChemistry['unknown']!;
    if (b.ratedCycles == null && b.calendarYears == null) return AgeingModel(base);
    return AgeingModel(ChemistryData(
      base.chemistry,
      base.maxWhPerKg,
      base.refWhPerKgLow,
      base.refWhPerKgHigh,
      base.dodMax,
      base.testTarget,
      b.ratedCycles ?? base.cycleLife,
      b.ratedCyclesDod ?? base.cycleDod,
      b.calendarYears ?? base.calendarYears,
      base.tempHalvingC,
      base.dodScaling,
      earliestTestDay: base.earliestTestDay,
      cutoffLowV: base.cutoffLowV,
      cutoffHighV: base.cutoffHighV,
      cutoffUnitsPer12V: base.cutoffUnitsPer12V,
    ));
  }

  double tempFactor(double batteryTempC) =>
      batteryTempC <= 25 ? 1.0 : math.pow(2, (batteryTempC - 25) / chem.tempHalvingC).toDouble();

  double calendarYearsAt(double batteryTempC) =>
      chem.calendarYears / tempFactor(batteryTempC);

  double calendarUsePerDay(double batteryTempC) =>
      1 / (calendarYearsAt(batteryTempC) * 365);

  /// [equivCycles] = daily discharge Wh ÷ usable Wh. [actualDod] = daily
  /// discharge ÷ total Wh (depth of the typical daily cycle).
  double cycleUsePerDay(double equivCycles, {double? actualDod}) {
    final scale = actualDod == null ? 1.0 : _relScale(actualDod);
    return equivCycles / (chem.cycleLife * scale);
  }

  /// Cycle-life multiplier relative to the rated depth.
  double _relScale(double dod) {
    final atRated = chem.scalingAt(chem.cycleDod);
    return chem.scalingAt(dod) / (atRated == 0 ? 1 : atRated);
  }

  double lifeUsedPerDay(double batteryTempC, double equivCycles,
          {double? actualDod}) =>
      calendarUsePerDay(batteryTempC) +
      cycleUsePerDay(equivCycles, actualDod: actualDod);

  /// Predicted health after [days] from an anchor health.
  double healthAfter(double days, double batteryTempC, double equivCycles,
          {double anchorHealth = 1.0, double? actualDod}) =>
      anchorHealth -
      0.2 * days * lifeUsedPerDay(batteryTempC, equivCycles, actualDod: actualDod);

  /// Days until health reaches [target] (default 0.80) from [current].
  double daysUntil(double current, double batteryTempC, double equivCycles,
      {double target = 0.80, double? actualDod}) {
    if (current <= target) return 0;
    final perDay = 0.2 * lifeUsedPerDay(batteryTempC, equivCycles, actualDod: actualDod);
    return perDay <= 0 ? double.infinity : (current - target) / perDay;
  }
}

/// Monthly battery temperature = area monthly mean + location offset.
double batteryTempC(double areaMonthlyMeanC, BatteryLocation loc) =>
    areaMonthlyMeanC + loc.offsetC;

class HealthEstimate {
  final double health;
  final double monthsTo80;
  final bool fromTest;
  final bool retestDue;
  final Explained<double> detail;
  const HealthEstimate(
      this.health, this.monthsTo80, this.fromTest, this.retestDue, this.detail);
}

/// Health today: start from the latest battery test (measurements win), else
/// from install date (or new), and integrate month by month with the area's
/// monthly temperatures.
HealthEstimate estimateHealth({
  required BatteryBank bank,
  required DateTime now,
  required double Function(int month) areaMeanTempC,
  required double equivCyclesPerDay,
  double? actualDod,
  List<BatteryTestRecord> tests = const [],
  Map<String, ChemistryData>? table,
}) {
  final model = AgeingModel.forBank(bank, table);
  final valid = tests.where((t) => t.counts).toList()
    ..sort((a, b) => a.date.compareTo(b.date));
  final last = valid.isEmpty ? null : valid.last;
  final anchorDate = last?.date ?? bank.installDate ?? now;
  final anchorHealth = last?.ratio.clamp(0.0, 1.2).toDouble() ?? 1.0;

  // Integrate day by day (cheap: ≤ a few thousand days).
  var health = anchorHealth;
  var d = DateTime(anchorDate.year, anchorDate.month, anchorDate.day);
  final end = DateTime(now.year, now.month, now.day);
  while (d.isBefore(end)) {
    final t = batteryTempC(areaMeanTempC(d.month), bank.location);
    health -= 0.2 * model.lifeUsedPerDay(t, equivCyclesPerDay, actualDod: actualDod);
    d = d.add(const Duration(days: 1));
  }
  final tNow = batteryTempC(areaMeanTempC(now.month), bank.location);
  final days = model.daysUntil(health, tNow, equivCyclesPerDay, actualDod: actualDod);

  // Re-test every 6 months, or when predicted health dropped > 0.10.
  final retest = last == null
      ? false
      : now.difference(last.date).inDays >= 182 || (anchorHealth - health) > 0.10;

  return HealthEstimate(
    health,
    days / 30.44,
    last != null,
    retest,
    Explained(health, 'batteryHealth', [
      ExplainLine.input('chemistry', text: bank.chemistry.name,
          estimated: bank.chemistry == Chemistry.unknown),
      ExplainLine.input('installDate',
          text: bank.installDate?.toIso8601String().substring(0, 7) ?? '—',
          estimated: bank.installDate == null),
      ExplainLine.input('batteryLocation', text: bank.location.name,
          estimated: !bank.locationAnswered || bank.location == BatteryLocation.notSure),
      ExplainLine.step('batteryTemp', value: tNow, unit: '°C'),
      ExplainLine.step('tempFactor', value: model.tempFactor(tNow)),
      ExplainLine.constant('ratedCycles', value: model.chem.cycleLife),
      ExplainLine.constant('ratedCyclesDod', value: model.chem.cycleDod * 100, unit: '%'),
      ExplainLine.constant('calendarYears', value: model.chem.calendarYears, unit: 'y'),
      ExplainLine.constant('tempHalvingC', value: model.chem.tempHalvingC, unit: '°C'),
      ExplainLine.step('equivCyclesPerDay', value: equivCyclesPerDay),
      if (last != null)
        ExplainLine.input('lastTest', value: last.ratio,
            text: last.date.toIso8601String().substring(0, 10)),
      const ExplainLine.constant('endOfLife', value: 0.80),
    ]),
  );
}
