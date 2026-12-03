import 'constants.dart';
import 'explain.dart';
import 'load.dart';
import 'models.dart';

/// Safety checks are warnings, never instructions. A check whose inputs are
/// missing is [CheckStatus.notChecked] — never a pass.
enum CheckStatus { ok, note, warning, stop, notChecked }

class SafetyCheck {
  final String id; // overVoltage | overload | surge | bankMismatch | chargeCurrent | mixedBattery
  final CheckStatus status;
  final Explained<double?> detail;

  /// Keys of missing inputs when not checked.
  final List<String> missing;
  const SafetyCheck(this.id, this.status, this.detail, {this.missing = const []});

  /// Every warning text ends with "ask a qualified technician".
  bool get needsTechnician => status != CheckStatus.ok;
}

/// String Voc at the coldest expected morning.
/// Voc_string = Voc × (1 + |coeff| × (25 − T_min)) × panels in series.
double stringVocCold(double voc, int inSeries, double tMinC,
    {double coeff = -0.0030}) =>
    voc * (1 + coeff * (tMinC - 25)) * inSeries;

SafetyCheck overVoltageCheck(
  List<PanelGroup> panels,
  Inverter inv, {
  required double? coldestMorningC,
  EngineConstants c = EngineConstants.defaults,
}) {
  final missing = <String>[];
  final g = panels.isEmpty ? null : panels.first;
  if (g?.vocV == null) missing.add('panelVoc');
  if (g?.panelsInSeries == null) missing.add('panelsInSeries');
  if (inv.maxPvV == null) missing.add('inverterMaxPvV');
  if (coldestMorningC == null) missing.add('areaMinTemp');
  if (missing.isNotEmpty) {
    return SafetyCheck('overVoltage', CheckStatus.notChecked,
        const Explained(null, 'overVoltage', []),
        missing: missing);
  }
  final coeff = g!.vocTempCoeff ?? c.defaultVocTempCoeff;
  var worst = 0.0;
  for (final p in panels) {
    if (p.vocV == null || p.panelsInSeries == null) continue;
    final v = stringVocCold(p.vocV!, p.panelsInSeries!, coldestMorningC!,
        coeff: p.vocTempCoeff ?? coeff);
    if (v > worst) worst = v;
  }
  final status = worst > inv.maxPvV!
      ? CheckStatus.stop
      : worst > inv.maxPvV! * 0.95
          ? CheckStatus.warning
          : CheckStatus.ok;
  return SafetyCheck(
    'overVoltage',
    status,
    Explained(worst, 'overVoltage', [
      ExplainLine.input('panelVoc', value: g.vocV, unit: 'V'),
      ExplainLine.input('panelsInSeries', value: g.panelsInSeries!.toDouble()),
      ExplainLine.input('areaMinTemp', value: coldestMorningC, unit: '°C'),
      ExplainLine(
          g.vocTempCoeff == null ? LineKind.assumption : LineKind.input,
          'vocTempCoeff',
          value: coeff * 100,
          unit: '%/°C',
          estimated: g.vocTempCoeff == null),
      ExplainLine.step('stringVoc', value: worst, unit: 'V'),
      ExplainLine.input('inverterMaxPvV', value: inv.maxPvV, unit: 'V'),
    ]),
  );
}

/// Peak simultaneous running W (max over hours of Σ running W of devices
/// that run in the same hour, using nameplate W, not duty-averaged).
double peakRunningW(List<Device> devices) {
  var peak = 0.0;
  for (var h = 0; h < 24; h++) {
    var s = 0.0;
    for (final d in devices) {
      if (runsInHour(d, h)) s += d.watts * d.activeQty;
    }
    if (s > peak) peak = s;
  }
  return peak;
}

List<SafetyCheck> overloadChecks(List<Device> devices, Inverter inv,
    {EngineConstants c = EngineConstants.defaults}) {
  final running = peakRunningW(devices);
  final out = <SafetyCheck>[];
  if (inv.ratedW == null) {
    out.add(const SafetyCheck('overload', CheckStatus.notChecked,
        Explained(null, 'overload', []),
        missing: ['inverterRatedW']));
  } else {
    out.add(SafetyCheck(
      'overload',
      running > inv.ratedW! ? CheckStatus.warning : CheckStatus.ok,
      Explained(running, 'overload', [
        ExplainLine.step('peakRunningW', value: running, unit: 'W'),
        ExplainLine.input('inverterRatedW', value: inv.ratedW, unit: 'W'),
      ]),
    ));
  }
  // Largest motor surge + other running W in the same hour.
  var worstSurge = 0.0;
  for (var h = 0; h < 24; h++) {
    final active = devices.where((d) => runsInHour(d, h)).toList();
    if (active.isEmpty) continue;
    final runningH = active.fold(0.0, (s, d) => s + d.watts * d.activeQty);
    for (final m in active.where((d) => d.isMotor)) {
      final surge = runningH - m.watts + m.watts * c.motorSurgeFactor;
      if (surge > worstSurge) worstSurge = surge;
    }
  }
  if (worstSurge > 0) {
    if (inv.surgeW == null) {
      out.add(const SafetyCheck('surge', CheckStatus.notChecked,
          Explained(null, 'surge', []),
          missing: ['inverterSurgeW']));
    } else {
      out.add(SafetyCheck(
        'surge',
        worstSurge > inv.surgeW! ? CheckStatus.warning : CheckStatus.ok,
        Explained(worstSurge, 'surge', [
          ExplainLine.constant('motorSurgeFactor', value: c.motorSurgeFactor),
          ExplainLine.step('worstSurgeW', value: worstSurge, unit: 'W'),
          ExplainLine.input('inverterSurgeW', value: inv.surgeW, unit: 'W'),
        ]),
      ));
    }
  }
  return out;
}

SafetyCheck bankMismatchCheck(
    {required double? bankV, required bool bankKnown, required double? inverterV}) {
  if (!bankKnown || bankV == null || inverterV == null) {
    return SafetyCheck('bankMismatch', CheckStatus.notChecked,
        const Explained(null, 'bankMismatch', []),
        missing: [
          if (!bankKnown) 'batteryConnection',
          if (inverterV == null) 'inverterBatteryV'
        ]);
  }
  final ok = (bankV - inverterV).abs() < 0.5 ||
      // 12.8/25.6/51.2 V lithium banks match 12/24/48 V inverters.
      (bankV / inverterV - 1).abs() < 0.08;
  return SafetyCheck(
    'bankMismatch',
    ok ? CheckStatus.ok : CheckStatus.stop,
    Explained(bankV, 'bankMismatch', [
      ExplainLine.step('bankV', value: bankV, unit: 'V'),
      ExplainLine.input('inverterBatteryV', value: inverterV, unit: 'V'),
    ]),
  );
}

/// Solar charge current needed at peak > controller max → "some solar is
/// wasted" note.
SafetyCheck chargeCurrentCheck(
    {required double arrayW, required double bankV, required double? maxChargeA,
    EngineConstants c = EngineConstants.defaults}) {
  if (maxChargeA == null) {
    return const SafetyCheck('chargeCurrent', CheckStatus.notChecked,
        Explained(null, 'chargeCurrent', []),
        missing: ['inverterMaxChargeA']);
  }
  // Realistic peak ≈ 80% of nameplate after losses and heat.
  final neededA = arrayW * 0.8 / bankV;
  return SafetyCheck(
    'chargeCurrent',
    neededA > maxChargeA ? CheckStatus.note : CheckStatus.ok,
    Explained(neededA, 'chargeCurrent', [
      ExplainLine.input('arrayW', value: arrayW, unit: 'W'),
      ExplainLine.assume('peakFraction', value: 0.8),
      ExplainLine.step('bankV', value: bankV, unit: 'V'),
      ExplainLine.step('neededA', value: neededA, unit: 'A'),
      ExplainLine.input('inverterMaxChargeA', value: maxChargeA, unit: 'A'),
    ]),
  );
}

SafetyCheck mixedBatteryCheck(BatteryBank b) => SafetyCheck(
      'mixedBattery',
      b.mixedOldNew ? CheckStatus.warning : CheckStatus.ok,
      const Explained(null, 'mixedBattery', []),
    );

/// All safety checks for a profile.
List<SafetyCheck> allSafetyChecks(SystemProfile p,
    {required double? coldestMorningC,
    required double bankV,
    EngineConstants c = EngineConstants.defaults}) {
  final arrayW = p.panels.fold(0.0, (s, g) => s + g.count * (g.pmaxW ?? 0));
  final bankKnown = p.battery.connection != BatteryConnection.unknown &&
      p.battery.unitV != null;
  return [
    overVoltageCheck(p.panels, p.inverter, coldestMorningC: coldestMorningC, c: c),
    ...overloadChecks(p.devices, p.inverter, c: c),
    bankMismatchCheck(
        bankV: bankV, bankKnown: bankKnown, inverterV: p.inverter.batteryV),
    chargeCurrentCheck(arrayW: arrayW, bankV: bankV, maxChargeA: p.inverter.maxChargeA, c: c),
    if (p.battery.mixedOldNew) mixedBatteryCheck(p.battery),
  ];
}
