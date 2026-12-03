import 'constants.dart';
import 'data.dart';
import 'dust.dart';
import 'load.dart';
import 'resolve.dart';

/// Per-hour inputs to the simulation beyond the weather.
class SimHour {
  final HourWeather weather;

  /// Sky-dust factor for this hour (1.0 = none / not checked).
  final double dustFactor;
  const SimHour(this.weather, {this.dustFactor = 1.0});
}

class HourResult {
  final DateTime time;
  final double pvAvailW; // after clipping
  final double pvClippedW; // lost to inverter limits
  final double loadW; // AC, incl. idle
  final double socStartWh;
  final double socEndWh;
  final double chargeWh;
  final double dischargeWh;
  final double wastedWh;
  final double shortWh; // DC Wh the battery could not give
  final double gridInWh;
  final double servedLoadWh; // AC Wh actually delivered
  const HourResult({
    required this.time,
    required this.pvAvailW,
    required this.pvClippedW,
    required this.loadW,
    required this.socStartWh,
    required this.socEndWh,
    required this.chargeWh,
    required this.dischargeWh,
    required this.wastedWh,
    required this.shortWh,
    required this.gridInWh,
    required this.servedLoadWh,
  });
}

class SimResult {
  final List<HourResult> hours;
  final ResolvedSystem sys;
  const SimResult(this.hours, this.sys);

  double get pvWh => hours.fold(0.0, (s, h) => s + h.pvAvailW);
  double get wastedWh => hours.fold(0.0, (s, h) => s + h.wastedWh);
  double get shortWh => hours.fold(0.0, (s, h) => s + h.shortWh);
  double get gridWh => hours.fold(0.0, (s, h) => s + h.gridInWh);
  double get dischargeWh => hours.fold(0.0, (s, h) => s + h.dischargeWh);
  double get chargeWh => hours.fold(0.0, (s, h) => s + h.chargeWh);
  double get servedWh => hours.fold(0.0, (s, h) => s + h.servedLoadWh);
  double get socEndWh => hours.isEmpty ? 0 : hours.last.socEndWh;
  bool get reachedFull =>
      hours.any((h) => h.socEndWh >= sys.capacityWh * 0.995);

  double socPct(HourResult h) =>
      sys.capacityWh <= 0 ? 0 : h.socEndWh / sys.capacityWh * 100;
}

/// PV DC power (W) for one hour, before inverter clipping.
double pvPowerW(
  ResolvedSystem sys,
  HourWeather w, {
  required double dustFactor,
  required double cleanliness,
  required bool gtiIncludesFacing,
  double correction = 1.0,
}) {
  if (w.gti <= 0) return 0;
  final c = sys.c;
  var total = 0.0;
  for (final g in sys.panels) {
    final facing = gtiIncludesFacing ? 1.0 : g.facingFactor;
    final tCell = w.airC + c.cellTempRise;
    final tempF = 1 + g.pmaxTempCoeff * (tCell - 25);
    total += g.count *
        g.pmaxW *
        facing *
        g.shadeFactor *
        g.ageingFactor *
        (w.gti / 1000) *
        dustFactor *
        cleanliness *
        c.systemLoss *
        tempF;
  }
  return (total * correction).clamp(0, double.infinity).toDouble();
}

/// Hourly battery simulation. Every hour of [hours] is one simulated hour.
SimResult simulate(
  ResolvedSystem sys,
  List<SimHour> hours, {
  required double startSocWh,
  double cleanliness = 1.0,
  bool gtiIncludesFacing = false,
  double correction = 1.0,
}) {
  final c = sys.c;
  final eff = c.inverterEff;
  final cap = sys.capacityWh;
  final floor = sys.floorWh;
  var soc = startSocWh.clamp(0.0, cap).toDouble();
  final out = <HourResult>[];
  for (final sh in hours) {
    final w = sh.weather;
    final month = w.time.month;
    final h = w.time.hour;
    final deviceW = hourlyDeviceLoadW(sys.devices, month)[h];
    final loadW = deviceW + sys.idleW;
    final demandDc = loadW / eff;

    var pv = pvPowerW(sys, w,
        dustFactor: sh.dustFactor,
        cleanliness: cleanliness,
        gtiIncludesFacing: gtiIncludesFacing,
        correction: correction);
    final raw = pv;
    if (sys.maxPvW != null) pv = pv < sys.maxPvW! ? pv : sys.maxPvW!;
    if (sys.maxChargeA != null) {
      final lim = sys.maxChargeA! * sys.bankV + demandDc;
      if (pv > lim) pv = lim;
    }
    final clipped = raw - pv;

    final start = soc;
    var charge = 0.0, discharge = 0.0, wasted = 0.0, shortDc = 0.0, gridIn = 0.0;

    if (sys.gridHours.contains(h)) {
      // Grid carries the load; PV and grid charge the battery.
      gridIn = demandDc;
      final head = cap - soc;
      final pvCharge = pv < head ? pv : head;
      wasted = pv - pvCharge;
      final head2 = head - pvCharge;
      final gridCharge = sys.gridChargeW < head2 ? sys.gridChargeW : head2;
      gridIn += gridCharge;
      charge = pvCharge + gridCharge;
    } else {
      final net = pv - demandDc;
      if (net >= 0) {
        final head = cap - soc;
        charge = net < head ? net : head;
        wasted = net - charge;
      } else {
        final need = -net;
        final avail = (soc - floor) > 0 ? soc - floor : 0.0;
        discharge = need < avail ? need : avail;
        shortDc = need - discharge;
      }
    }
    soc = soc + charge - discharge;
    final served = (demandDc - shortDc) * eff;
    out.add(HourResult(
      time: w.time,
      pvAvailW: pv,
      pvClippedW: clipped,
      loadW: loadW,
      socStartWh: start,
      socEndWh: soc,
      chargeWh: charge,
      dischargeWh: discharge,
      wastedWh: wasted,
      shortWh: shortDc,
      gridInWh: gridIn,
      servedLoadWh: served,
    ));
  }
  return SimResult(out, sys);
}

/// Build simulation hours from weather + AOD normal (dust-in-sky factor).
List<SimHour> simHours(List<HourWeather> weather,
    {double? Function(DateTime)? aodNormal, EngineConstants? c}) {
  final k = c ?? EngineConstants.defaults;
  return [
    for (final w in weather)
      SimHour(w,
          dustFactor: (w.aod != null && aodNormal != null && aodNormal(w.time) != null)
              ? dustSkyFactor(w.aod! - aodNormal(w.time)!, k)
              : 1.0)
  ];
}
