import 'constants.dart';
import 'data.dart';
import 'explain.dart';
import 'models.dart';
import 'resolve.dart';
import 'safety.dart';
import 'sizing.dart';
import 'truth.dart';

/// One line of an installer report. Verdicts are fixed by the app: the
/// report model has no way to edit or drop a check.
class ReportCheck {
  final String id;
  final CheckStatus status;
  final Explained<double?>? detail;

  /// Inputs the check needed but did not have ("not checked — ask your
  /// technician").
  final List<String> missing;
  const ReportCheck(this.id, this.status, {this.detail, this.missing = const []});
}

/// Every check, always in this order. A report lists all of them.
const kReportCheckIds = [
  'labelConsistency',
  'weight',
  'sizingPanels',
  'sizingBattery',
  'overVoltage',
  'overload',
  'surge',
  'bankMismatch',
  'chargeCurrent',
  'mixedBattery',
  'noonPanelCheck',
];

class SystemReport {
  final SystemProfile system;
  final ResolvedSystem sys;
  final SizingResult sizing;
  final List<ReportCheck> _checks;
  final DateTime createdAt;
  SystemReport._(this.system, this.sys, this.sizing, List<ReportCheck> checks, this.createdAt)
      : _checks = List.unmodifiable(checks);

  /// Read-only: every check in [kReportCheckIds] order.
  List<ReportCheck> get checks => _checks;
  ReportCheck check(String id) => _checks.firstWhere((c) => c.id == id);
}

double? _unitWh(BatteryBank b) => b.unitKWh != null
    ? b.unitKWh! * 1000
    : (b.unitV != null && b.unitAh != null ? b.unitV! * b.unitAh! : null);

/// Quote / sizing and handover report: system details, label-consistency
/// and weight checks, sizing, every safety check and the noon panel check if
/// done. Uses the same engine as the family app.
SystemReport buildSystemReport({
  required SystemProfile profile,
  required Climatology climatology,
  required DateTime now,
  PanelCheckResult? noonCheck,
  Map<String, ChemistryData>? chemistry,
  EngineConstants c = EngineConstants.defaults,
}) {
  final sys = resolve(profile, c: c, now: now);
  final b = profile.battery;
  final checks = <String, ReportCheck>{};

  // Label consistency (V × Ah vs printed Wh).
  final lc = b.unitV != null && b.unitAh != null
      ? labelConsistency(b.unitV!, b.unitAh!, b.labelWhPerUnit)
      : null;
  checks['labelConsistency'] = lc == null
      ? ReportCheck('labelConsistency', CheckStatus.notChecked,
          missing: [if (b.unitV == null || b.unitAh == null) 'batterySize', if (b.labelWhPerUnit == null) 'printedWh'])
      : ReportCheck('labelConsistency', lc.value ? CheckStatus.ok : CheckStatus.warning,
          detail: lc.map<double?>((v) => v ? 1 : 0));

  // Weight plausibility.
  final wh = _unitWh(b);
  if (wh == null || b.weightKgPerUnit == null) {
    checks['weight'] = ReportCheck('weight', CheckStatus.notChecked,
        missing: [if (wh == null) 'batterySize', if (b.weightKgPerUnit == null) 'weightKg']);
  } else {
    final w = weightPlausibility(
        labelWh: wh, weightKg: b.weightKgPerUnit!, chemistry: b.chemistry, table: chemistry);
    checks['weight'] = ReportCheck('weight',
        w.verdict == WeightVerdict.tooLight ? CheckStatus.warning : CheckStatus.ok,
        detail: w.detail.map<double?>((v) => v));
  }

  // Sizing (climatology, worst month).
  final worst = climatology.worstMonth;
  final siz = sizing(sys, worstSunHours: worst.ghiKWh, worstMonthTempC: worst.tMean, month: now.month);
  // Sizing on defaults is not a pass: unknown sizes or no devices → not checked.
  final panelsKnown = profile.panels.isNotEmpty && profile.panels.every((g) => g.pmaxW != null);
  final batteryKnown = b.unitAh != null || b.unitKWh != null;
  final devicesKnown = profile.devices.isNotEmpty;
  checks['sizingPanels'] = ReportCheck('sizingPanels',
      !panelsKnown || !devicesKnown ? CheckStatus.notChecked : siz.panelsOk ? CheckStatus.ok : CheckStatus.warning,
      detail: siz.neededKWp.map<double?>((v) => v),
      missing: [if (!panelsKnown) 'panels', if (!devicesKnown) 'devices']);
  checks['sizingBattery'] = ReportCheck('sizingBattery',
      !batteryKnown || !devicesKnown ? CheckStatus.notChecked : siz.batteryOk ? CheckStatus.ok : CheckStatus.warning,
      detail: siz.neededBankWh.map<double?>((v) => v),
      missing: [if (!batteryKnown) 'batterySize', if (!devicesKnown) 'devices']);

  // Every safety check.
  final safety = allSafetyChecks(profile,
      coldestMorningC: climatology.coldestMorningC, bankV: sys.bankV, c: c);
  for (final s in [...safety, mixedBatteryCheck(b)]) {
    checks.putIfAbsent(s.id, () => ReportCheck(s.id, s.status, detail: s.detail, missing: s.missing));
  }
  // Overload / surge with no inverter rating come back as one check; make
  // sure both lines exist.
  for (final id in ['overload', 'surge']) {
    checks.putIfAbsent(id, () => ReportCheck(id, CheckStatus.notChecked, missing: const ['inverterRatedW']));
  }

  // Noon panel check (only if done).
  checks['noonPanelCheck'] = noonCheck == null || noonCheck.verdict == PanelCheckVerdict.notValid
      ? const ReportCheck('noonPanelCheck', CheckStatus.notChecked, missing: ['noonCheck'])
      : ReportCheck('noonPanelCheck',
          noonCheck.verdict == PanelCheckVerdict.ok ? CheckStatus.ok : CheckStatus.warning,
          detail: noonCheck.detail.map<double?>((v) => v));

  return SystemReport._(profile, sys, siz, [for (final id in kReportCheckIds) checks[id]!], now);
}
