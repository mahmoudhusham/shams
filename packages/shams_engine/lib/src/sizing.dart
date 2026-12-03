import 'constants.dart';
import 'explain.dart';
import 'load.dart';
import 'models.dart';
import 'resolve.dart';

/// Runtime (hours) for a chosen set of devices from the current battery
/// state: remaining usable Wh × INVERTER_EFF / (Σ average W + idle W).
Explained<double> runtimeHours(
  ResolvedSystem sys,
  List<Device> devices, {
  double socFraction = 1.0,
  required int month,
}) {
  final c = sys.c;
  final remainingDc =
      (sys.capacityWh * socFraction - sys.floorWh).clamp(0.0, double.infinity);
  final avgW = devices.fold(0.0, (s, d) => s + d.avgWPerUnit(month) * d.activeQty);
  final total = avgW + sys.idleW;
  final hours = total <= 0 ? double.infinity : remainingDc * c.inverterEff / total;
  return Explained(hours, 'runtime', [
    ExplainLine.input('bankWh', value: sys.bankWh, unit: 'Wh'),
    ExplainLine.input('batteryHealth', value: sys.health),
    ExplainLine.constant('dod', value: sys.dod),
    ExplainLine.constant('inverterEff', value: c.inverterEff),
    ExplainLine.input('socNow', value: socFraction * 100, unit: '%'),
    ExplainLine.step('usableAcWh', value: remainingDc * c.inverterEff, unit: 'Wh'),
    for (final d in devices.where((d) => d.activeQty > 0))
      ExplainLine.input('device:${d.kind}',
          value: d.avgWPerUnit(month) * d.activeQty, unit: 'W'),
    ExplainLine.input('idleW', value: sys.idleW, unit: 'W'),
    ExplainLine.step('totalW', value: total, unit: 'W'),
    ...sys.lines,
  ]);
}

class DailyNeed {
  final double deviceWh;
  final double idleWh;
  final double nightDeviceWh;
  final double nightIdleWh;
  const DailyNeed(
      this.deviceWh, this.idleWh, this.nightDeviceWh, this.nightIdleWh);
  double get totalWh => deviceWh + idleWh;
  double get nightWh => nightDeviceWh + nightIdleWh;
}

DailyNeed dailyNeed(List<Device> devices, double idleW, int month,
    {int nightFrom = 18, int nightTo = 6}) {
  final n = windowLength(nightFrom, nightTo);
  return DailyNeed(
    deviceDailyWh(devices, month),
    idleW * 24,
    deviceNightWh(devices, month, from: nightFrom, to: nightTo),
    idleW * n,
  );
}

/// Tonight's balance: night need vs usable AC energy from a full battery.
Explained<double> nightShortfall(ResolvedSystem sys, int month) {
  final need = dailyNeed(sys.devices, sys.idleW, month);
  final usable = sys.usableAcWh;
  final short = need.nightWh - usable;
  return Explained(short, 'nightShort', [
    ExplainLine.step('nightDeviceWh', value: need.nightDeviceWh, unit: 'Wh'),
    ExplainLine.step('nightIdleWh', value: need.nightIdleWh, unit: 'Wh'),
    ExplainLine.step('nightWh', value: need.nightWh, unit: 'Wh'),
    ExplainLine.step('usableAcWh', value: usable, unit: 'Wh'),
    ...sys.lines,
  ]);
}

class SizingResult {
  final Explained<double> neededKWp;
  final double haveKWp;
  final Explained<double> neededBankWh;
  final double neededAhAtBankV;
  final double haveAh;
  final double haveWh;
  const SizingResult(this.neededKWp, this.haveKWp, this.neededBankWh,
      this.neededAhAtBankV, this.haveAh, this.haveWh);
  bool get panelsOk => haveKWp >= neededKWp.value;
  bool get batteryOk => haveWh >= neededBankWh.value;
}

/// Sizing:
///  needed kWp = daily Wh (incl. idle × 24) /
///               (worst-month sun-hours × SYSTEM_LOSS × temperature factor ×
///                average cleanliness × 1000)
///  needed bank Wh = night Wh (incl. idle) / (DOD_MAX × INVERTER_EFF)
SizingResult sizing(
  ResolvedSystem sys, {
  required double worstSunHours,
  required double worstMonthTempC,
  required int month,
  double? temperatureFactor,
}) {
  final c = sys.c;
  final need = dailyNeed(sys.devices, sys.idleW, month);
  final coeff = sys.panels.isEmpty
      ? c.defaultPmaxTempCoeff
      : sys.panels.first.pmaxTempCoeff;
  final tf = temperatureFactor ??
      (1 + coeff * (worstMonthTempC + c.cellTempRise - 25));
  final combined = c.systemLoss * tf * c.sizingAvgCleanliness;
  final kwp = need.totalWh / (worstSunHours * combined * 1000);
  final bankWh = need.nightWh / (sys.dod * c.inverterEff);
  return SizingResult(
    Explained(kwp, 'sizingPanels', [
      ExplainLine.step('dailyDeviceWh', value: need.deviceWh, unit: 'Wh'),
      ExplainLine.step('dailyIdleWh', value: need.idleWh, unit: 'Wh'),
      ExplainLine.step('dailyWh', value: need.totalWh, unit: 'Wh'),
      ExplainLine.input('worstSunHours', value: worstSunHours, unit: 'h'),
      ExplainLine.constant('systemLoss', value: c.systemLoss),
      ExplainLine.step('heatFactor', value: tf),
      ExplainLine.constant('avgCleanliness', value: c.sizingAvgCleanliness),
      ExplainLine.step('combinedFactor', value: combined),
      ...sys.lines,
    ]),
    sys.kWp,
    Explained(bankWh, 'sizingBattery', [
      ExplainLine.step('nightWh', value: need.nightWh, unit: 'Wh'),
      ExplainLine.constant('dod', value: sys.dod),
      ExplainLine.constant('inverterEff', value: c.inverterEff),
      ExplainLine.input('bankV', value: sys.bankV, unit: 'V'),
      ...sys.lines,
    ]),
    bankWh / sys.bankV,
    sys.bankAh,
    sys.bankWh,
  );
}

/// Expected gain (Wh/day) from cleaning panels.
double cleaningGainWh(double dailyPvWhAtCurrent, double cleanliness) =>
    cleanliness <= 0 ? 0 : dailyPvWhAtCurrent * (1 / cleanliness - 1);

EngineConstants get defaultConstants => EngineConstants.defaults;
