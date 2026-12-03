import 'accuracy.dart';
import 'ageing.dart';
import 'constants.dart';
import 'correction.dart';
import 'data.dart';
import 'dust.dart';
import 'explain.dart';
import 'load.dart';
import 'models.dart';
import 'resolve.dart';
import 'safety.dart';
import 'simulation.dart';
import 'sizing.dart';
import 'soiling.dart';
import 'solar.dart';

enum WeatherSource { forecast, cachedForecast, climatology }

class NightPoint {
  final DateTime time;
  final double socPct;
  final bool short;
  const NightPoint(this.time, this.socPct, this.short);
}

class TomorrowSun {
  final double expectedKWh;
  final bool dustStorm;
  final double dustReductionPct; // vs no dust
  final double maxGustKmh;
  final bool strongWind;
  final bool dustChecked;
  final Explained<double> detail;
  const TomorrowSun(this.expectedKWh, this.dustStorm, this.dustReductionPct,
      this.maxGustKmh, this.strongWind, this.dustChecked, this.detail);
}

enum WarningKind {
  panelsTooSmall,
  batteryTooSmall,
  nightShort,
  rarelyFull,
  cleanPanels,
  stormTomorrow,
  strongWind,
  driftClean,
  batteryRetest,
  belowEndOfLife,
}

class PlanWarning {
  final WarningKind kind;
  final Map<String, double> values;
  const PlanWarning(this.kind, [this.values = const {}]);
}

class HomePlan {
  final ResolvedSystem sys;
  final WeatherSource source;
  final Duration? forecastAge;
  final SimResult day; // base day 00:00 → next day 24:00 (48 h)
  final List<NightPoint> night;
  final DateTime sunset, sunrise;
  final double socAtSunsetPct;
  final DateTime? runsOutAt;
  final List<Device> nightDevices;
  final Explained<double> nightShortWh; // DC Wh short tonight (sim)
  final Explained<double> runsOutDetail;
  final TomorrowSun tomorrow;
  final HealthEstimate health;
  final CleanlinessState cleanliness;
  final bool cleanlinessEstimated;
  final double cleaningGainWhPerDay;
  final SizingResult? sizing;
  final List<SafetyCheck> safety;
  final AccuracyReport accuracy;
  final List<PlanWarning> warnings;
  final double correction;
  final bool dustChecked;

  const HomePlan({
    required this.sys,
    required this.source,
    required this.forecastAge,
    required this.day,
    required this.night,
    required this.sunset,
    required this.sunrise,
    required this.socAtSunsetPct,
    required this.runsOutAt,
    required this.nightDevices,
    required this.nightShortWh,
    required this.runsOutDetail,
    required this.tomorrow,
    required this.health,
    required this.cleanliness,
    required this.cleanlinessEstimated,
    required this.cleaningGainWhPerDay,
    required this.sizing,
    required this.safety,
    required this.accuracy,
    required this.warnings,
    required this.correction,
    required this.dustChecked,
  });

  /// Whole plan is an estimate if any input was defaulted, or no forecast.
  bool get isEstimate =>
      sys.isEstimate || source == WeatherSource.climatology || cleanlinessEstimated;
}

class PlanInputs {
  final SystemProfile profile;
  final DateTime now;
  final Climatology? climatology;
  final Forecast? forecast;
  final bool forecastIsCached;
  final AodNormals? aodNormals;
  final EngineConstants c;
  final CorrectionPrior prior;
  final Map<String, ChemistryData>? chemistry;
  const PlanInputs({
    required this.profile,
    required this.now,
    this.climatology,
    this.forecast,
    this.forecastIsCached = false,
    this.aodNormals,
    this.c = EngineConstants.defaults,
    this.prior = const CorrectionPrior(),
    this.chemistry,
  });
}

DateTime _at(DateTime day, double hour) =>
    DateTime(day.year, day.month, day.day).add(Duration(minutes: (hour * 60).round()));

/// Default climatology (central Sudan) when the area file is missing.
Climatology fallbackClimatology(double lat, double lon) => Climatology(
      'fallback',
      lat,
      lon,
      const [
        MonthClimate(1, 5.6, 23.5, 15.5, 31.5),
        MonthClimate(2, 6.2, 25.5, 17, 34),
        MonthClimate(3, 6.7, 29, 20.5, 37.5),
        MonthClimate(4, 7.0, 32, 23.5, 40.5),
        MonthClimate(5, 6.9, 34, 26.5, 41.5),
        MonthClimate(6, 6.6, 33.5, 26.5, 41),
        MonthClimate(7, 6.0, 31.5, 25.5, 38),
        MonthClimate(8, 5.9, 30.5, 25, 37),
        MonthClimate(9, 6.2, 31.5, 25.5, 38.5),
        MonthClimate(10, 6.0, 31, 24, 38.5),
        MonthClimate(11, 5.7, 27.5, 20, 35),
        MonthClimate(12, 5.4, 24.5, 16.5, 32),
      ],
      source: 'built-in fallback',
    );

HomePlan buildPlan(PlanInputs inp) {
  final p = inp.profile;
  final c = inp.c;
  final now = inp.now;
  final clim = inp.climatology ?? fallbackClimatology(15.6, 32.5);
  final lat = clim.lat, lon = clim.lon;

  // "Tonight" belongs to yesterday's evening before sunrise.
  final todaySun = sunTimes(lat, lon, now);
  final baseDay = (now.hour + now.minute / 60) < todaySun.sunriseHour
      ? DateTime(now.year, now.month, now.day).subtract(const Duration(days: 1))
      : DateTime(now.year, now.month, now.day);
  final nextDay = baseDay.add(const Duration(days: 1));

  // Weather: forecast if it covers the day, else climatology.
  WeatherSource source = WeatherSource.climatology;
  List<HourWeather> hoursFor(DateTime d) {
    final f = inp.forecast?.dayHours(d);
    if (f != null) return f;
    return clim.hoursFor(d);
  }

  final fBase = inp.forecast?.dayHours(baseDay);
  if (fBase != null) {
    source = inp.forecastIsCached ? WeatherSource.cachedForecast : WeatherSource.forecast;
  }
  final gtiIncludesFacing = fBase != null;
  final w48 = [...hoursFor(baseDay), ...hoursFor(nextDay)];
  // Mixing forecast and climatology changes the facing convention; keep the
  // second day on the same source as the first.
  final w48c = gtiIncludesFacing && inp.forecast?.dayHours(nextDay) == null
      ? [...hoursFor(baseDay), ...hoursFor(baseDay).map((h) => HourWeather(
          time: h.time.add(const Duration(days: 1)), gti: h.gti, airC: h.airC))]
      : w48;

  double? normalFor(DateTime t) => inp.aodNormals == null || p.areaId == null
      ? null
      : inp.aodNormals!.normal(p.areaId!, t.month);
  final dustChecked = gtiIncludesFacing && w48c.any((h) => h.aod != null) && inp.aodNormals != null;
  final sh = simHours(w48c, aodNormal: dustChecked ? normalFor : null, c: c);

  // Cleanliness: advance stored state to today with forecast conditions.
  final soil = SoilingModel(c: c);
  final cleanEstimated = p.cleanliness == null;
  var clean = p.cleanliness ??
      CleanlinessState(value: c.sizingAvgCleanliness, asOf: baseDay, variance: 0.003);
  final cond = <DateTime, DayConditions>{};
  if (inp.forecast != null) {
    final byDay = <DateTime, List<HourWeather>>{};
    for (final h in inp.forecast!.hours) {
      byDay.putIfAbsent(DateTime(h.time.year, h.time.month, h.time.day), () => []).add(h);
    }
    for (final e in byDay.entries) {
      cond[e.key] = DayConditions(
        dustStorm: isDustStormDay(e.value.map((h) => h.dust), c),
        rainMm: e.value.fold(0.0, (s, h) => s + (h.precipMm ?? 0)),
      );
    }
  }
  clean = soil.advance(clean, baseDay, conditions: cond);

  final correction = householdCorrection(p.dailyLogs, prior: inp.prior, on: now);

  // Pass 1 (health = 1) for cycle use, pass 2 with estimated health.
  final sys1 = resolve(p, c: c, health: 1.0);
  double areaMean(int m) => clim.month(m).tMean;
  final warm1 = simulate(sys1, sh.sublist(0, 24),
      startSocWh: sys1.floorWh + sys1.usableDcWh * 0.5,
      cleanliness: clean.value, gtiIncludesFacing: gtiIncludesFacing, correction: correction);
  final cycles = sys1.usableDcWh <= 0 ? 0.0 : warm1.dischargeWh / sys1.usableDcWh;
  final health = estimateHealth(
    bank: p.battery,
    now: now,
    areaMeanTempC: areaMean,
    equivCyclesPerDay: cycles,
    actualDod: sys1.bankWh <= 0 ? null : warm1.dischargeWh / sys1.bankWh,
    tests: p.batteryTests,
    table: inp.chemistry,
  );
  final healthKnown = health.fromTest || p.battery.installDate != null;
  final sys = resolve(p, c: c, health: healthKnown ? health.health.clamp(0.05, 1.2) : null);

  // Warm-up a day, then run the 48 h from its end state.
  final warm = simulate(sys, sh.sublist(0, 24),
      startSocWh: sys.floorWh + sys.usableDcWh * 0.5,
      cleanliness: clean.value, gtiIncludesFacing: gtiIncludesFacing, correction: correction);
  final day = simulate(sys, sh,
      startSocWh: warm.socEndWh,
      cleanliness: clean.value, gtiIncludesFacing: gtiIncludesFacing, correction: correction);

  // Night window: sunset of base day → sunrise of next day.
  final sunB = inp.forecast?.sun[_ymd(baseDay)] ?? sunTimes(lat, lon, baseDay);
  final sunN = inp.forecast?.sun[_ymd(nextDay)] ?? sunTimes(lat, lon, nextDay);
  final sunset = _at(baseDay, sunB.sunsetHour);
  final sunrise = _at(nextDay, sunN.sunriseHour);
  final night = <NightPoint>[];
  DateTime? runsOut;
  double shortWh = 0;
  double socAtSunset = 0;
  for (final h in day.hours) {
    final end = h.time.add(const Duration(hours: 1));
    if (end.isAfter(sunset) && !h.time.isAfter(sunrise)) {
      if (night.isEmpty) {
        socAtSunset = sys.capacityWh <= 0 ? 0 : h.socStartWh / sys.capacityWh * 100;
        night.add(NightPoint(h.time, socAtSunset, false));
      }
      night.add(NightPoint(end, day.socPct(h), h.shortWh > 0));
      shortWh += h.shortWh;
      if (runsOut == null && h.shortWh > 0) {
        final frac = h.dischargeWh / (h.dischargeWh + h.shortWh);
        runsOut = h.time.add(Duration(minutes: (frac * 60).round()));
      }
    }
  }
  final nightDevices = [
    for (final d in sys.devices)
      if (d.activeQty > 0 &&
          hourRange(sunset.hour, sunrise.hour).any((hr) => runsInHour(d, hr)))
        d
  ];

  // Tomorrow's sun (next day 24 h).
  final next = day.hours.sublist(24);
  final nextW = w48c.sublist(24);
  final pvNoDust = nextW.fold(0.0, (s, w) => s + pvPowerW(sys, w,
      dustFactor: 1, cleanliness: clean.value,
      gtiIncludesFacing: gtiIncludesFacing, correction: correction));
  final pvDust = next.fold(0.0, (s, h) => s + h.pvAvailW + h.pvClippedW);
  final storm = isDustStormDay(nextW.map((h) => h.dust), c);
  final gust = nextW.fold(0.0, (m, h) => (h.gustKmh ?? 0) > m ? h.gustKmh! : m);
  final tomorrow = TomorrowSun(
    pvDust / 1000,
    storm,
    pvNoDust <= 0 ? 0 : (1 - pvDust / pvNoDust) * 100,
    gust,
    gust > 60,
    dustChecked,
    Explained(pvDust / 1000, 'tomorrowKWh', [
      ExplainLine.input('kWp', value: sys.kWp, unit: 'kWp'),
      ExplainLine.input('weatherSource', text: source.name,
          estimated: source == WeatherSource.climatology),
      ExplainLine.step('sunKWhPerM2',
          value: nextW.fold(0.0, (s, w) => s + w.gti) / 1000, unit: 'kWh/m²'),
      ExplainLine.step('cleanliness', value: clean.value),
      ExplainLine.step('dustReduction',
          value: pvNoDust <= 0 ? 0 : (1 - pvDust / pvNoDust) * 100, unit: '%'),
      ExplainLine.constant('systemLoss', value: c.systemLoss),
      ExplainLine.step('correction', value: correction),
      if (!dustChecked) const ExplainLine.assume('dustNotChecked', value: 1.0),
      ...sys.lines,
    ]),
  );

  // Sizing from climatology.
  final worst = clim.worstMonth;
  final siz = sizing(sys,
      worstSunHours: worst.ghiKWh, worstMonthTempC: worst.tMean, month: now.month);

  final safety = allSafetyChecks(p,
      coldestMorningC: inp.climatology?.coldestMorningC, bankV: sys.bankV, c: c);

  final acc = accuracyReport(p, hasForecast: source != WeatherSource.climatology);

  // Warnings
  final warnings = <PlanWarning>[];
  if (!siz.panelsOk) {
    warnings.add(PlanWarning(WarningKind.panelsTooSmall,
        {'need': siz.neededKWp.value, 'have': siz.haveKWp}));
  }
  if (!siz.batteryOk) {
    warnings.add(PlanWarning(WarningKind.batteryTooSmall,
        {'needAh': siz.neededAhAtBankV, 'haveAh': siz.haveAh, 'bankV': sys.bankV}));
  }
  if (shortWh > 0) {
    warnings.add(PlanWarning(WarningKind.nightShort, {'wh': shortWh * c.inverterEff}));
  }
  if (sys.chemistry.isLeadAcid) {
    // 7 days of today's weather: never full → shortens life.
    var s = day.hours[23].socEndWh;
    var everFull = false;
    for (var i = 0; i < 7 && !everFull; i++) {
      final r = simulate(sys, sh.sublist(0, 24),
          startSocWh: s, cleanliness: clean.value,
          gtiIncludesFacing: gtiIncludesFacing, correction: correction);
      everFull = r.reachedFull;
      s = r.socEndWh;
    }
    if (!everFull) warnings.add(const PlanWarning(WarningKind.rarelyFull));
  }
  final gain = cleaningGainWh(warm.pvWh, clean.value);
  if (soil.shouldPromptCleaning(clean.value)) {
    warnings.add(PlanWarning(WarningKind.cleanPanels, {'gainWh': gain}));
  }
  if (storm) {
    warnings.add(PlanWarning(WarningKind.stormTomorrow, {'pct': tomorrow.dustReductionPct}));
  }
  if (tomorrow.strongWind) {
    warnings.add(PlanWarning(WarningKind.strongWind, {'gust': gust}));
  }
  if (driftDetected(p.dailyLogs)) warnings.add(const PlanWarning(WarningKind.driftClean));
  if (health.retestDue) warnings.add(const PlanWarning(WarningKind.batteryRetest));
  if (health.health < c.endOfLifeHealth) {
    warnings.add(PlanWarning(WarningKind.belowEndOfLife, {'health': health.health}));
  }

  final runsOutDetail = Explained<double>(
    runsOut == null ? -1 : runsOut.difference(sunset).inMinutes / 60,
    'runsOut',
    [
      ExplainLine.step('socAtSunset', value: socAtSunset, unit: '%'),
      ExplainLine.step('capacityWh', value: sys.capacityWh, unit: 'Wh'),
      ExplainLine.constant('dod', value: sys.dod),
      ExplainLine.constant('inverterEff', value: c.inverterEff),
      ExplainLine.input('idleW', value: sys.idleW, unit: 'W'),
      for (final d in nightDevices)
        ExplainLine.input('device:${d.kind}',
            value: d.avgWPerUnit(now.month) * d.activeQty, unit: 'W'),
      ExplainLine.input('weatherSource', text: source.name,
          estimated: source == WeatherSource.climatology),
      ExplainLine.step('cleanliness', value: clean.value),
      ExplainLine.step('batteryHealth', value: sys.health),
      ...sys.lines,
    ],
  );

  return HomePlan(
    sys: sys,
    source: source,
    forecastAge: inp.forecast?.age(now),
    day: day,
    night: night,
    sunset: sunset,
    sunrise: sunrise,
    socAtSunsetPct: socAtSunset,
    runsOutAt: runsOut,
    nightDevices: nightDevices,
    nightShortWh: Explained(shortWh * c.inverterEff, 'nightShortSim', runsOutDetail.lines),
    runsOutDetail: runsOutDetail,
    tomorrow: tomorrow,
    health: health,
    cleanliness: clean,
    cleanlinessEstimated: cleanEstimated,
    cleaningGainWhPerDay: gain,
    sizing: siz,
    safety: safety,
    accuracy: acc,
    warnings: warnings,
    correction: correction,
    dustChecked: dustChecked,
  );
}

String _ymd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
