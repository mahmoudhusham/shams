/// SYNTHETIC daily logs for the ML correction model — NOT real data.
///
/// Until real households send daily logs (they never leave the phone; a
/// future opt-in export would be needed), the `ml/` package trains on logs
/// generated here from the same PV model the app uses, with a hidden
/// "truth" the app does not know:
///   - a per-household factor (wiring, mismatch, inverter losses) 0.78–1.0
///   - a seasonal heat loss the model under-states (−3% at the June peak)
///   - a true dust-in-sky slope of 0.28 (the app assumes 0.35)
///   - true soiling 0.25–0.6 %/day, cleaning every 10–45 days
///   - forecast error (±6%) and inverter-display rounding (0.1 kWh)
/// `true_*` columns are for evaluation only and are never features.
///
///   dart run bin/synth_logs.dart [out.csv] [households] [days]
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:shams_engine/shams_engine.dart';

const kTrueDustSlope = 0.28;
const kTrueSeasonAmp = 0.03;

void main(List<String> args) {
  final out = args.isNotEmpty ? args[0] : '../../ml/data/synthetic_logs.csv';
  final nHouse = args.length > 1 ? int.parse(args[1]) : 80;
  final nDays = args.length > 2 ? int.parse(args[2]) : 730;
  final rng = math.Random(42);
  final dataDir = Directory('../../data');
  final areas = parseCsv(File('${dataDir.path}/areas.csv').readAsStringSync())
      .map((r) => r['id']!)
      .toList();
  final clim = {
    for (final a in areas)
      a: Climatology.fromJson(jsonDecode(
              File('${dataDir.path}/climatology/$a.json').readAsStringSync())
          as Map<String, dynamic>)
  };
  const c = EngineConstants.defaults;
  const soil = SoilingModel();
  final start = DateTime(2024, 1, 1);

  double gauss() {
    final u1 = math.max(1e-12, rng.nextDouble()), u2 = rng.nextDouble();
    return math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * u2);
  }

  final b = StringBuffer(
      'household,area,date,predicted_kwh,actual_kwh,delta_aod,sky_dust_factor,'
      'est_cleanliness,storm,rain_mm,true_factor,true_cleanliness,synthetic\n');
  for (var h = 0; h < nHouse; h++) {
    final area = areas[rng.nextInt(areas.length)];
    final cl = clim[area]!;
    final facing = [Facing.south, Facing.south, Facing.flat, Facing.east, Facing.west][rng.nextInt(5)];
    final profile = SystemProfile(
      id: 'h$h',
      name: 'h$h',
      areaId: area,
      panels: [
        PanelGroup(
            count: 2 + rng.nextInt(7),
            pmaxW: [300.0, 400.0, 450.0, 550.0, 600.0][rng.nextInt(5)],
            facing: facing,
            shade: rng.nextDouble() < 0.8 ? Shade.none : Shade.some,
            ageYears: rng.nextInt(4).toDouble()),
      ],
      battery: const BatteryBank(chemistry: Chemistry.gel, unitV: 12, unitAh: 200, unitCount: 2),
      devices: const [],
    );
    final sys = resolve(profile, c: c, health: 1.0);
    final trueFactor = 0.78 + 0.22 * rng.nextDouble();
    final trueSoilRate = 0.0025 + 0.0035 * rng.nextDouble();
    final logProb = 0.4 + 0.5 * rng.nextDouble();
    final tapsCleaned = rng.nextDouble() < 0.7; // tells the app when cleaning
    var trueClean = 1.0;
    var est = 1.0;
    var nextClean = 10 + rng.nextInt(36);
    for (var d = 0; d < nDays; d++) {
      final date = start.add(Duration(days: d));
      final m = date.month;
      // Weather.
      final haboob = m >= 4 && m <= 8;
      final storm = rng.nextDouble() < (haboob ? 0.05 : 0.008);
      final dAod = storm ? 1.0 + 1.5 * rng.nextDouble() : 0.12 * gauss();
      final rainy = m >= 7 && m <= 9 && rng.nextDouble() < 0.12;
      final rain = rainy ? 2 + 28 * rng.nextDouble() : 0.0;
      final cloud = (rainy ? 0.55 + 0.3 * rng.nextDouble() : 1 - 0.08 * rng.nextDouble())
          .clamp(0.3, 1.0);
      final forecastCloud = (cloud * (1 + 0.06 * gauss())).clamp(0.25, 1.05);
      final cond = DayConditions(dustStorm: storm, rainMm: rain);
      // Panel dirt: truth and the app's estimate.
      trueClean = rain > c.rainCleanMm
          ? trueClean + (1 - trueClean) / 2
          : trueClean - trueSoilRate - (storm ? 0.10 + 0.1 * rng.nextDouble() : 0);
      trueClean = trueClean.clamp(0.3, 1.0);
      est = soil.stepValue(est, cond);
      if (--nextClean <= 0) {
        trueClean = 1.0;
        if (tapsCleaned) est = 1.0;
        nextClean = 10 + rng.nextInt(36);
      }
      // Daily PV.
      final doy = date.difference(DateTime(date.year)).inDays + 1;
      final season = 1 - kTrueSeasonAmp * (0.5 - 0.5 * math.cos(2 * math.pi * (doy - 172) / 365 + math.pi));
      final appDust = dustSkyFactor(dAod, c);
      final trueDust = (1 - kTrueDustSlope * math.max(0, dAod)).clamp(0.5, 1.0);
      var pred = 0.0, act = 0.0;
      for (final w in cl.hoursFor(date)) {
        final wf = HourWeather(time: w.time, gti: w.gti * forecastCloud, airC: w.airC);
        final wa = HourWeather(time: w.time, gti: w.gti * cloud, airC: w.airC);
        pred += pvPowerW(sys, wf, dustFactor: appDust, cleanliness: est, gtiIncludesFacing: false);
        act += pvPowerW(sys, wa, dustFactor: trueDust, cleanliness: trueClean, gtiIncludesFacing: false);
      }
      act *= trueFactor * season;
      if (rng.nextDouble() > logProb) continue; // user skipped today's log
      final actKWh = (act / 1000 * 10).round() / 10; // inverter shows 0.1 kWh
      b.writeln([
        'h$h', area, _ymd(date), (pred / 1000).toStringAsFixed(3), actKWh.toStringAsFixed(1),
        dAod.toStringAsFixed(3), appDust.toStringAsFixed(3), est.toStringAsFixed(4),
        storm ? 1 : 0, rain.toStringAsFixed(1), trueFactor.toStringAsFixed(4),
        trueClean.toStringAsFixed(4), 1,
      ].join(','));
    }
  }
  File(out)
    ..createSync(recursive: true)
    ..writeAsStringSync(b.toString());
  stdout.writeln('wrote $out (SYNTHETIC: $nHouse households × $nDays days)');
}

String _ymd(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
