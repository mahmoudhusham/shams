import 'data.dart';
import 'models.dart';
import 'safety.dart';
import 'sizing.dart';

/// Opt-in anonymous test summary ("Data sharing" in the brief). The payload
/// holds only the fields in data/share_allowlist.json; tests compare them.

/// Exactly the allowlisted field names (mirrors data/share_allowlist.json).
const kShareRequired = [
  'install_id', 'app_version', 'state', 'city', 'month', 'year', 'chemistry',
  'bank_v', 'label_wh', 'age_band', 'location', 'capacity_ratio', 'outcome',
];
const kShareOptional = ['system_kwp', 'sizing_status', 'safety_warnings'];
const kShareSafetyIds = ['overVoltage', 'overload', 'surge', 'bankMismatch', 'chargeCurrent'];

/// Phone-side anomaly rules (applied again on the server).
const kShareMaxPer30Days = 3;
const kShareMaxRatio = 1.15;

double roundTo(double v, double step) => (v / step).round() * step;

/// Battery age band: <1 / 1–2 / 2–4 / 4+ years.
String ageBand(DateTime? installDate, DateTime now) {
  if (installDate == null) return '<1';
  final y = now.difference(installDate).inDays / 365.25;
  return y < 1 ? '<1' : y < 2 ? '1-2' : y < 4 ? '2-4' : '4+';
}

/// Why a test is or isn't sent.
enum ShareEligibility {
  ok,
  early,
  cutoffNotNormal,
  labelWatts,
  inconclusive,
  implausibleRatio,
  rateLimited,
}

/// Only valid tests are sent: not early, cutoff "normal", load from the
/// inverter screen or a watt meter, a real outcome, ratio ≤ 1.15, and at most
/// 3 sent from this install in 30 days.
ShareEligibility shareEligibility(BatteryTestRecord r,
    {List<DateTime> sentAt = const [], DateTime? now}) {
  if (r.ratio.isNaN || r.outcome == 'inconclusive') {
    return ShareEligibility.inconclusive;
  }
  if (r.early) return ShareEligibility.early;
  if (r.cutoff != 'normal') return ShareEligibility.cutoffNotNormal;
  if (r.loadSource == 'labels') return ShareEligibility.labelWatts;
  if (r.ratio > kShareMaxRatio) return ShareEligibility.implausibleRatio;
  final t = now ?? r.date;
  final recent =
      sentAt.where((d) => t.difference(d).inDays.abs() < 30).length;
  if (recent >= kShareMaxPer30Days) return ShareEligibility.rateLimited;
  return ShareEligibility.ok;
}

/// The payload for one test, or null if the test must not be sent.
Map<String, Object?>? sharePayload({
  required BatteryTestRecord test,
  required SystemProfile profile,
  required Area area,
  required String installId,
  required String appVersion,
  double? bankV,
  double? labelWh,
  double? systemKWp,
  SizingResult? sizing,
  List<SafetyCheck> safety = const [],
  List<DateTime> sentAt = const [],
  DateTime? now,
}) {
  if (shareEligibility(test, sentAt: sentAt, now: now) != ShareEligibility.ok) {
    return null;
  }
  final wh = test.labelWh ?? labelWh;
  final v = test.bankV ?? bankV;
  if (wh == null || wh <= 0 || v == null || v <= 0) return null;
  final b = profile.battery;
  final sizingStatus = sizing == null
      ? 'unknown'
      : sizing.panelsOk && sizing.batteryOk
          ? 'ok'
          : !sizing.panelsOk && !sizing.batteryOk
              ? 'bothShort'
              : sizing.panelsOk
                  ? 'batteryShort'
                  : 'panelsShort';
  final fired = {for (final s in safety) s.id: s.status == CheckStatus.stop || s.status == CheckStatus.warning};
  return {
    'install_id': installId,
    'app_version': appVersion,
    'state': area.stateEn,
    'city': area.shareCity,
    'month': test.date.month,
    'year': test.date.year,
    'chemistry': test.chemistry ?? b.chemistry.name,
    'bank_v': v,
    'label_wh': roundTo(wh, 500).round(),
    'age_band': ageBand(b.installDate, test.date),
    'location': b.locationAnswered ? b.location.name : BatteryLocation.notSure.name,
    'capacity_ratio': double.parse(roundTo(test.ratio, 0.05).toStringAsFixed(2)),
    'outcome': test.outcome,
    if (systemKWp != null && systemKWp > 0)
      'system_kwp': double.parse(roundTo(systemKWp, 0.5).toStringAsFixed(1)),
    'sizing_status': sizingStatus,
    'safety_warnings': {for (final id in kShareSafetyIds) id: fired[id] ?? false},
  };
}
