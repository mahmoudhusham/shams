import 'dart:math';

import 'package:shams_engine/shams_engine.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

void main() {
  group('Hourly simulation — energy conservation (property test)', () {
    test('PV in + grid in = load out/eff + Δbattery + wasted (+ short) within 0.1%', () {
      final rnd = Random(42);
      for (var trial = 0; trial < 500; trial++) {
        final chem = Chemistry.values[rnd.nextInt(Chemistry.values.length)];
        final devices = [
          for (var i = 0; i < rnd.nextInt(8); i++)
            Device(
              id: 'd$i',
              kind: 'custom',
              watts: 5 + rnd.nextDouble() * 1500,
              qty: 1 + rnd.nextInt(4),
              block: TimeBlock.values[rnd.nextInt(TimeBlock.values.length)],
              hours: rnd.nextDouble() * 24,
              duty: rnd.nextBool() ? null : rnd.nextDouble(),
              isFridge: rnd.nextInt(5) == 0,
            )
        ];
        final grid = GridAvailability.values[rnd.nextInt(4)];
        final p = SystemProfile(
          id: 'p',
          name: 'p',
          panels: [
            PanelGroup(
                count: 1 + rnd.nextInt(12),
                pmaxW: rnd.nextBool() ? null : 50 + rnd.nextDouble() * 750,
                facing: Facing.values[rnd.nextInt(5)],
                shade: Shade.values[rnd.nextInt(4)],
                ageYears: rnd.nextDouble() * 15)
          ],
          battery: BatteryBank(
              chemistry: chem,
              unitV: [2.0, 6.0, 12.0, 12.8, 24.0][rnd.nextInt(5)],
              unitAh: rnd.nextBool() ? null : 7 + rnd.nextDouble() * 393,
              unitCount: 1 + rnd.nextInt(8),
              connection: BatteryConnection.values[rnd.nextInt(4)]),
          inverter: Inverter(
              maxPvW: rnd.nextBool() ? null : 200 + rnd.nextDouble() * 5000,
              maxChargeA: rnd.nextBool() ? null : 5 + rnd.nextDouble() * 120,
              idleW: rnd.nextBool() ? null : 5 + rnd.nextDouble() * 80,
              acChargeA: rnd.nextBool() ? null : 1 + rnd.nextDouble() * 60),
          devices: devices,
          grid: GridSupply(
              availability: grid,
              hours: rnd.nextBool()
                  ? null
                  : [for (var h = 0; h < 24; h++) if (rnd.nextInt(4) == 0) h],
              chargesBattery: rnd.nextBool()),
        );
        final sys = resolve(p, health: 0.3 + rnd.nextDouble() * 0.8);
        final start = DateTime(2026, 1 + rnd.nextInt(12), 1 + rnd.nextInt(28));
        final hours = [
          for (var h = 0; h < 24; h++)
            SimHour(
              HourWeather(
                time: start.add(Duration(hours: h)),
                gti: (h > 6 && h < 18) ? rnd.nextDouble() * 1100 : 0,
                airC: 10 + rnd.nextDouble() * 40,
              ),
              dustFactor: 0.5 + rnd.nextDouble() * 0.5,
            )
        ];
        final r = simulate(sys, hours,
            startSocWh: rnd.nextDouble() * sys.capacityWh,
            cleanliness: 0.5 + rnd.nextDouble() * 0.5,
            correction: 0.7 + rnd.nextDouble() * 0.5);
        final eff = sys.c.inverterEff;
        final dSoc = r.socEndWh - r.hours.first.socStartWh;
        final inflow = r.pvWh + r.gridWh;
        final outflow = r.servedWh / eff + dSoc + r.wastedWh;
        final scale = max(1.0, inflow.abs() + r.dischargeWh);
        expect((inflow - outflow).abs() / scale, lessThan(0.001),
            reason: 'trial $trial');
        // SOC stays within [0, capacity] and never below the floor by discharge.
        for (final h in r.hours) {
          expect(h.socEndWh, lessThanOrEqualTo(sys.capacityWh + 1e-6));
          expect(h.socEndWh, greaterThanOrEqualTo(min(h.socStartWh, sys.floorWh) - 1e-6));
        }
      }
    });
  });

  group('Load profile', () {
    test('coverage wraps past midnight and handles half hours', () {
      expect(coverage(TimeBlock.night, 10, 20), 1);
      expect(coverage(TimeBlock.night, 10, 5), 1);
      expect(coverage(TimeBlock.night, 10, 6), 0);
      expect(coverage(TimeBlock.morning, 0.5, 6), 0.5);
      expect(coverage(TimeBlock.allDay, 24, 13), 1);
    });
  });

  group('Label OCR parser', () {
    test('panel label', () {
      final p = parseLabel('''
Maximum Power (Pmax): 550W
Open Circuit Voltage (Voc) 49.50V
Short Circuit Current (Isc): 14.0A
Temperature Coefficient of Pmax -0.35%/°C
Temperature Coefficient of Voc: -0.27 %/°C''');
      expect(p['pmaxW'], 550);
      expect(p['vocV'], 49.5);
      expect(p['iscA'], 14.0);
      expect(p['pmaxTempCoeffPct'], -0.35);
      expect(p['vocTempCoeffPct'], -0.27);
    });

    test('battery label with Arabic digits', () {
      final p = parseLabel('GEL BATTERY ١٢V ٢٠٠Ah  2400Wh');
      expect(p['ah'], 200);
      expect(p['batteryV'], 12);
      expect(p['wh'], 2400);
    });

    test('inverter label: kVA and W → W wins', () {
      final p = parseLabel('''
Rated Power: 3KVA/3000W
Surge Power 6000VA
Battery Voltage 24VDC
Max PV Array Open Circuit Voltage 145VDC
Max Solar Charging Current 60A
Max AC Charging Current 30A''');
      expect(p['ratedW'], 3000);
      expect(p['kva'], 3);
      expect(p['surgeW'], 6000);
      expect(p['inverterBatteryV'], 24);
      expect(p['maxPvV'], 145);
      expect(p['maxChargeA'], 60);
      expect(p['acChargeA'], 30);
    });

    test('fridge label', () {
      expect(parseLabel('Energy consumption 310 kWh/annum')['kwhPerYear'], 310);
    });
  });

  group('Notifications', () {
    test('max 1 per day, storm beats others, quiet hours except test end', () {
      final d = DateTime(2026, 12, 3);
      final picked = selectNotifications([
        NoteCandidate(NoteKind.dailyLog, d.add(const Duration(hours: 18))),
        NoteCandidate(NoteKind.stormAlert, d.add(const Duration(hours: 17))),
        NoteCandidate(NoteKind.cleanPanels, d.add(const Duration(hours: 8))),
        NoteCandidate(NoteKind.cleanPanels, d.add(const Duration(hours: 23))),
        NoteCandidate(NoteKind.batteryTestEnd, d.add(const Duration(hours: 26))),
      ]);
      expect(picked.map((n) => n.kind),
          [NoteKind.stormAlert, NoteKind.batteryTestEnd]);
      expect(isQuietHour(DateTime(2026, 1, 1, 6, 59)), isTrue);
      expect(isQuietHour(DateTime(2026, 1, 1, 7)), isFalse);
    });

    test('a day already used gets nothing more', () {
      final d = DateTime(2026, 12, 3);
      expect(
          selectNotifications([NoteCandidate(NoteKind.stormAlert, d.add(const Duration(hours: 9)))],
              alreadySentOn: {d}),
          isEmpty);
    });
  });

  group('Truth checks', () {
    test('label consistency ±5%', () {
      expect(labelConsistency(12, 200, 2400)!.value, isTrue);
      expect(labelConsistency(12, 200, 3000)!.value, isFalse);
      expect(labelConsistency(12, 200, null), isNull);
    });

    test('lithium weight plausibility', () {
      expect(weightPlausibility(labelWh: 2560, weightKg: 22, chemistry: Chemistry.lifepo4).verdict,
          WeightVerdict.plausible);
      expect(weightPlausibility(labelWh: 5120, weightKg: 20, chemistry: Chemistry.lifepo4).verdict,
          WeightVerdict.tooLight);
    });

    test('target reached without alarm → consistent; 0.6–target → worn', () {
      expect(evaluateBatteryTest(labelWh: 4800, chemistry: Chemistry.gel,
              deliveredWh: 3400, hours: 7.6, alarmed: false).outcome,
          BatteryTestOutcome.consistent);
      expect(evaluateBatteryTest(labelWh: 4800, chemistry: Chemistry.gel,
              deliveredWh: 2800, hours: 6, alarmed: true).outcome,
          BatteryTestOutcome.wornOrOptimistic);
      expect(evaluateBatteryTest(labelWh: 4800, chemistry: Chemistry.gel,
              deliveredWh: 1000, hours: 2, alarmed: false, inconclusive: true).outcome,
          BatteryTestOutcome.inconclusive);
    });

    test('time-weighted delivered Wh from readings every 30 min', () {
      final t0 = DateTime(2026, 1, 1, 19);
      final wh = deliveredBatteryWh([
        LoadReading(t0, 400),
        LoadReading(t0.add(const Duration(minutes: 30)), 500),
      ], t0.add(const Duration(hours: 1)));
      expect(wh, closeTo((200 + 250) / 0.9, 1e-6));
    });

    test('noon panel check', () {
      final sys = resolve(workedProfile(), health: 1.0);
      final r = noonPanelCheck(
          sys: sys, actualW: 800, gti: 950, airC: 35,
          at: DateTime(2026, 1, 1, 12, 30), gtiIncludesFacing: true);
      expect(r.predictedW, greaterThan(1400));
      expect(r.verdict, PanelCheckVerdict.low);
      final late = noonPanelCheck(
          sys: sys, actualW: 800, gti: 950, airC: 35,
          at: DateTime(2026, 1, 1, 16), gtiIncludesFacing: true);
      expect(late.verdict, PanelCheckVerdict.notValid);
    });
  });

  group('Safety', () {
    test('overload and surge', () {
      final checks = overloadChecks(workedDevices, const Inverter(ratedW: 3000, surgeW: 6000));
      expect(checks.first.status, CheckStatus.ok);
      final small = overloadChecks(workedDevices, const Inverter(ratedW: 500, surgeW: 900));
      expect(small.every((c) => c.status == CheckStatus.warning), isTrue);
    });

    test('bank mismatch', () {
      expect(bankMismatchCheck(bankV: 24, bankKnown: true, inverterV: 48).status,
          CheckStatus.stop);
      expect(bankMismatchCheck(bankV: 25.6, bankKnown: true, inverterV: 24).status,
          CheckStatus.ok);
      expect(bankMismatchCheck(bankV: 24, bankKnown: false, inverterV: 24).status,
          CheckStatus.notChecked);
    });
  });

  group('Quote check', () {
    test('offer with too small a battery is flagged; over-voltage stop shown', () {
      final q = checkQuote(
        const Quote(panelCount: 4, panelW: 550, panelVoc: 49.5, panelsInSeries: 4,
            chemistry: Chemistry.gel, batteryV: 12, batteryAh: 200, batteryCount: 2,
            connection: BatteryConnection.series, inverterW: 3000, inverterSurgeW: 6000,
            inverterBatteryV: 24, inverterMaxPvV: 145),
        workedProfile(),
        worstSunHours: 5.5, worstMonthTempC: 27.5, coldestMorningC: 15, month: 1,
      );
      expect(q.lines.firstWhere((l) => l.item == 'panels').verdict, QuoteVerdict.larger);
      expect(q.lines.firstWhere((l) => l.item == 'battery').verdict, QuoteVerdict.tooSmall);
      expect(q.safety.firstWhere((s) => s.id == 'overVoltage').status, CheckStatus.stop);
    });
  });

  group('Correction model', () {
    test('median ratio, shrunk toward prior; drift detection', () {
      final logs = [
        for (var i = 0; i < 20; i++)
          DailyLog(date: DateTime(2026, 3, 1).add(Duration(days: i)),
              actualKWh: 8.0 * (i < 13 ? 0.95 : 0.7), predictedKWh: 8.0)
      ];
      final k = householdCorrection(logs.sublist(0, 13), on: DateTime(2026, 3, 14));
      expect(k, closeTo(0.95 * 13 / 18 + 1.0 * 5 / 18, 0.01));
      expect(driftDetected(logs), isTrue);
      expect(driftDetected(logs.sublist(0, 13)), isFalse);
    });
  });

  group('Accuracy meter', () {
    test('missing inputs ordered by impact', () {
      final p = workedProfile();
      final r = accuracyReport(p, hasForecast: false);
      expect(r.percent, inInclusiveRange(1, 99));
      expect(r.missing.first.key, 'acc.batteryTest');
      final w = r.missing.map((i) => i.weight).toList();
      expect(w, [...w]..sort((a, b) => b.compareTo(a)));
    });
  });

  group('CSV + areas', () {
    test('parser handles quotes and Arabic', () {
      final rows = parseCsv('id,state_ar,state_en,name_ar,name_en,lat,lon\n'
          'omdurman,الخرطوم,Khartoum,أم درمان,"Omdurman",15.64,32.48\n');
      final a = Area.fromCsv('id,state_ar,state_en,name_ar,name_en,lat,lon\n'
          'omdurman,الخرطوم,Khartoum,أم درمان,"Omdurman",15.64,32.48\n');
      expect(rows.single['name_en'], 'Omdurman');
      expect(a.single.matches('ام درمان'), isTrue);
      expect(a.single.matches('omdur'), isTrue);
    });

    test('sun times for Khartoum are plausible', () {
      final s = sunTimes(15.6, 32.5, DateTime(2026, 12, 3));
      expect(s.sunriseHour, inInclusiveRange(5.8, 6.8));
      expect(s.sunsetHour, inInclusiveRange(17.0, 18.0));
    });

    test('profile JSON round trip', () {
      final p = workedProfile();
      final back = SystemProfile.fromJson(p.toJson());
      expect(back.toJson().toString(), p.toJson().toString());
    });
  });
}
