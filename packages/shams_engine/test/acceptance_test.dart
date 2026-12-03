import 'package:shams_engine/shams_engine.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

void main() {
  const month = 1; // October–March fridge season; duty is fixed at 0.4 anyway.

  group('Worked example — Omdurman', () {
    final sys = resolve(workedProfile(), health: 1.0);

    test('panels 4 × 550 W south → 2.2 kWp', () {
      expect(sys.kWp, closeTo(2.2, 1e-9));
    });

    test('battery 2 × 12 V 200 Ah gel in series → 24 V, 4,800 Wh', () {
      expect(sys.bankV, 24);
      expect(sys.bankAh, 200);
      expect(sys.bankWh, 4800);
    });

    test('device energy: 3,985 Wh + idle 840 Wh = 4,825 Wh/day', () {
      expect(fridge.dailyWh(month), closeTo(1440, 1e-9));
      expect(fans.dailyWh(month), closeTo(1500, 1e-9));
      expect(leds.dailyWh(month), closeTo(270, 1e-9));
      expect(tv.dailyWh(month), closeTo(320, 1e-9));
      expect(chargers.dailyWh(month), closeTo(80, 1e-9));
      expect(pump.dailyWh(month), closeTo(375, 1e-9));
      final need = dailyNeed(workedDevices, 35, month);
      expect(need.deviceWh, closeTo(3985, 1e-6));
      expect(need.idleWh, 840);
      expect(need.totalWh, closeTo(4825, 1e-6));
    });

    test('usable battery 2,160 Wh AC → fridge + 2 fans ≈ 8.8 h', () {
      expect(sys.usableAcWh, closeTo(2160, 1e-9));
      final r = runtimeHours(sys, [fridge, fans], month: month);
      expect(r.value, closeTo(8.8, 0.05));
      expect(r.lines.any((l) => l.key == 'idleW' && l.value == 35), isTrue);
    });

    test('night need 6 pm–6 am = 2,685 + 420 = 3,105 Wh → short by 945 Wh', () {
      final need = dailyNeed(workedDevices, 35, month);
      expect(need.nightDeviceWh, closeTo(2685, 1e-6));
      expect(need.nightIdleWh, 420);
      expect(need.nightWh, closeTo(3105, 1e-6));
      expect(nightShortfall(sys, month).value, closeTo(945, 1e-6));
    });

    test('sizing: ≈ 1.17 kWp needed (has 2.2 ✓), ≈ 288 Ah at 24 V (has 200 ✗)', () {
      final s = sizing(sys,
          worstSunHours: 5.5, worstMonthTempC: 27.5, month: month,
          temperatureFactor: 0.89);
      expect(s.neededKWp.value, closeTo(1.17, 0.01));
      expect(s.panelsOk, isTrue);
      expect(s.neededAhAtBankV, closeTo(288, 0.6));
      expect(s.batteryOk, isFalse);
      // The heat factor also falls out of the climate: 27.5 °C air → 0.89.
      final s2 = sizing(sys, worstSunHours: 5.5, worstMonthTempC: 27.5, month: month);
      expect(s2.neededKWp.lines.firstWhere((l) => l.key == 'heatFactor').value,
          closeTo(0.89, 1e-9));
    });

    test('weight check: 41 kg per 12 V 200 Ah gel → 58.5 Wh/kg > 45 → flag', () {
      final w = weightPlausibility(labelWh: 2400, weightKg: 41, chemistry: Chemistry.gel);
      expect(w.whPerKg, closeTo(58.5, 0.05));
      expect(w.verdict, WeightVerdict.tooLight);
    });

    test('battery test at 400 W displayed: ≈ 7.6 h expected; alarm at 5.35 h → ratio 0.55', () {
      expect(400 / 0.9, closeTo(444, 0.5));
      expect(4800 * testTarget(Chemistry.gel), 3360);
      expect(expectedTestHours(4800, Chemistry.gel, 400), closeTo(7.6, 0.05));
      final start = DateTime(2026, 12, 1, 19);
      final end = start.add(const Duration(minutes: 321)); // 5.35 h
      final delivered = deliveredBatteryWh([LoadReading(start, 400)], end);
      expect(delivered, closeTo(2376, 3));
      final r = evaluateBatteryTest(
          labelWh: 4800, chemistry: Chemistry.gel, deliveredWh: delivered,
          hours: 5.35, alarmed: true);
      expect(r.ratio, closeTo(0.55, 0.005));
      expect(r.outcome, BatteryTestOutcome.muchLess);
      // Updated: fridge + 2 fans ≈ 4.8 h.
      final updated = resolve(workedProfile(), health: r.ratio);
      expect(runtimeHours(updated, [fridge, fans], month: month).value, closeTo(4.8, 0.06));
    });

    test('safety: 4 × Voc 49.5 V in series at 15 °C → ≈ 204 V; STOP vs 145 V, OK vs 400 V', () {
      expect(stringVocCold(49.5, 4, 15), closeTo(204, 0.1));
      final p = workedProfile();
      final stop = overVoltageCheck(p.panels, p.inverter, coldestMorningC: 15);
      expect(stop.status, CheckStatus.stop);
      expect(stop.detail.value, closeTo(203.94, 0.01));
      final ok = overVoltageCheck(p.panels,
          const Inverter(maxPvV: 400), coldestMorningC: 15);
      expect(ok.status, CheckStatus.ok);
    });
  });

  group('Offline / backend down', () {
    final clim = fallbackClimatology(15.64, 32.48);

    test('no network: results render from climatology, labelled estimate (no forecast)', () {
      final plan = buildPlan(PlanInputs(
          profile: workedProfile(), now: DateTime(2026, 12, 3, 17), climatology: clim));
      expect(plan.source, WeatherSource.climatology);
      expect(plan.isEstimate, isTrue);
      expect(plan.night, isNotEmpty);
      expect(plan.tomorrow.expectedKWh, greaterThan(0));
      expect(plan.dustChecked, isFalse);
    });

    test('backend down: last cached forecast is used, with its age', () {
      final now = DateTime(2026, 12, 3, 17);
      final fetched = now.subtract(const Duration(hours: 5));
      final hours = [
        for (var d = 0; d < 3; d++)
          ...clim.hoursFor(DateTime(2026, 12, 3 + d)).map((h) =>
              HourWeather(time: h.time, gti: h.gti * 1.05, airC: h.airC))
      ];
      final f = Forecast('omdurman', Facing.south, fetched, hours);
      final plan = buildPlan(PlanInputs(
          profile: workedProfile(), now: now, climatology: clim,
          forecast: f, forecastIsCached: true));
      expect(plan.source, WeatherSource.cachedForecast);
      expect(plan.forecastAge, const Duration(hours: 5));
    });
  });

  group('Soiling', () {
    const m = SoilingModel();
    final cleanedAt = DateTime(2026, 11, 1);

    test('cleaned 10 days ago, no rain → 0.96; storm → 0.81; cleaned → 1.0; 6 mm rain at 0.81 → 0.905', () {
      final s0 = m.cleaned(cleanedAt);
      final s10 = m.advance(s0, cleanedAt.add(const Duration(days: 10)));
      expect(s10.value, closeTo(0.96, 1e-9));
      final storm = m.step(s10, const DayConditions(dustStorm: true));
      expect(storm.value, closeTo(0.81, 0.005));
      expect(m.cleaned(DateTime(2026, 11, 12)).value, 1.0);
      expect(m.stepValue(0.81, const DayConditions(rainMm: 6)), closeTo(0.905, 1e-9));
      expect(m.shouldPromptCleaning(storm.value), isTrue);
    });
  });

  group('Dust in sky', () {
    test('ΔAOD 1.1 → 0.615; 2.0 → 0.5 floor; < 0 → 1.0', () {
      expect(dustSkyFactor(1.5 - 0.4), closeTo(0.615, 1e-9));
      expect(dustSkyFactor(2.0), 0.5);
      expect(dustSkyFactor(-0.3), 1.0);
    });
  });

  group('Battery ageing', () {
    final model = AgeingModel(kDefaultChemistry['gel']!);
    const t = 35.0; // hot room in Khartoum: 30 °C mean + 5

    test('temperature factor 2.38, calendar life ≈ 4.2 y, life used ≈ 0.68 / y', () {
      expect(batteryTempC(30, BatteryLocation.hotRoom), t);
      expect(model.tempFactor(t), closeTo(2.38, 0.005));
      expect(model.calendarYearsAt(t), closeTo(4.2, 0.01));
      expect(model.lifeUsedPerDay(t, 0.6) * 365, closeTo(0.68, 0.01));
    });

    test('health ≈ 0.86 after 1 y, ≈ 0.73 after 2 y, 0.80 after ≈ 1.5 y', () {
      expect(model.healthAfter(365, t, 0.6), closeTo(0.86, 0.01));
      expect(model.healthAfter(730, t, 0.6), closeTo(0.73, 0.01));
      expect(model.daysUntil(1.0, t, 0.6) / 365, closeTo(1.5, 0.05));
    });

    test('a test result of 0.90 at year 1 replaces 0.86 and the model continues from 0.90', () {
      final install = DateTime(2025, 1, 1);
      final testDate = DateTime(2026, 1, 1);
      const bank = BatteryBank(
          chemistry: Chemistry.gel, location: BatteryLocation.hotRoom, locationAnswered: true);
      final b = BatteryBank(
          chemistry: bank.chemistry, location: bank.location,
          locationAnswered: true, installDate: install);
      final before = estimateHealth(
          bank: b, now: testDate, areaMeanTempC: (_) => 30, equivCyclesPerDay: 0.6);
      expect(before.health, closeTo(0.86, 0.01));
      final after = estimateHealth(
          bank: b, now: testDate, areaMeanTempC: (_) => 30, equivCyclesPerDay: 0.6,
          tests: [BatteryTestRecord(date: testDate, ratio: 0.90, outcome: 'consistent',
              deliveredWh: 0, hours: 0)]);
      expect(after.health, closeTo(0.90, 1e-9));
      expect(after.fromTest, isTrue);
      final later = estimateHealth(
          bank: b, now: testDate.add(const Duration(days: 365)),
          areaMeanTempC: (_) => 30, equivCyclesPerDay: 0.6,
          tests: [BatteryTestRecord(date: testDate, ratio: 0.90, outcome: 'consistent',
              deliveredWh: 0, hours: 0)]);
      expect(later.health, closeTo(0.90 - 0.2 * 0.676, 0.01));
    });

    test('battery location skipped → +5 °C offset and estimate', () {
      expect(BatteryLocation.notSure.offsetC, 5);
      final h = estimateHealth(
          bank: const BatteryBank(chemistry: Chemistry.gel),
          now: DateTime(2026, 6, 1), areaMeanTempC: (_) => 30, equivCyclesPerDay: 0.5);
      final loc = h.detail.lines.firstWhere((l) => l.key == 'batteryLocation');
      expect(loc.estimated, isTrue);
      expect(h.detail.lines.firstWhere((l) => l.key == 'batteryTemp').value, 35);
      expect(h.detail.isEstimate, isTrue);
    });
  });

  group('UX rules in the engine', () {
    test('5,500 W for one panel → "did you mean 550 W?"', () {
      final r = checkSanity('panelW', 5500);
      expect(r.ok, isFalse);
      expect(r.suggestion, 550);
      expect(checkSanity('panelW', 550).ok, isTrue);
      expect(checkSanity('batteryAh', 2000).suggestion, 200);
    });

    test('skipped safety inputs → not checked, never a pass', () {
      final p = SystemProfile(
          id: 'x', name: 'x',
          panels: const [PanelGroup(count: 4)],
          devices: workedDevices);
      final checks = allSafetyChecks(p, coldestMorningC: null, bankV: 24);
      for (final ch in checks) {
        expect(ch.status, isNot(CheckStatus.ok), reason: ch.id);
      }
      expect(checks.where((c) => c.status == CheckStatus.notChecked).length,
          greaterThanOrEqualTo(4));
    });

    test('toggling one fan off moves the "runs out at" time later', () {
      final clim = fallbackClimatology(15.64, 32.48);
      // Small battery so it runs out.
      final small = workedProfile().copyWith(
          battery: const BatteryBank(chemistry: Chemistry.gel, unitV: 12,
              unitAh: 100, unitCount: 2, connection: BatteryConnection.series));
      final now = DateTime(2026, 12, 3, 17);
      final a = buildPlan(PlanInputs(profile: small, now: now, climatology: clim));
      final fewerFans = small.copyWith(devices: [
        for (final d in small.devices) d.id == 'fans' ? d.copyWith(whatIfQty: 1) : d
      ]);
      final b = buildPlan(PlanInputs(profile: fewerFans, now: now, climatology: clim));
      expect(a.runsOutAt, isNotNull);
      expect(b.runsOutAt == null || b.runsOutAt!.isAfter(a.runsOutAt!), isTrue);
    });
  });
}
