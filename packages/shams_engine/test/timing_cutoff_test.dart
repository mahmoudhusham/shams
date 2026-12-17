import 'package:shams_engine/shams_engine.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

void main() {
  group('Battery-test cutoff (worked-example 24 V lead-acid bank)', () {
    CutoffCheck c(double? v) =>
        cutoffCheck(switchOffV: v, bankV: 24, chemistry: Chemistry.gel);

    test('19.6 V (9.8 V per block) → unusually low + deep-discharge warning', () {
      final r = c(19.6);
      expect(r.perUnitV, closeTo(9.8, 1e-9));
      expect(r.verdict, CutoffVerdict.low);
      expect(r.deepDischargeWarning, isTrue);
    });
    test('23.2 V (11.6 V per block) → set high', () {
      expect(c(23.2).verdict, CutoffVerdict.high);
      expect(c(23.2).deepDischargeWarning, isFalse);
    });
    test('21.0 V → normal', () => expect(c(21.0).verdict, CutoffVerdict.normal));
    test('nothing entered → not checked', () {
      expect(c(null).verdict, CutoffVerdict.notChecked);
    });
    test('LiFePO4 bands are per cell (24 V nominal = 8 cells)', () {
      CutoffCheck l(double v) =>
          cutoffCheck(switchOffV: v, bankV: 24, chemistry: Chemistry.lifepo4);
      expect(l(20.0).verdict, CutoffVerdict.low); // 2.5 V/cell
      expect(l(22.4).verdict, CutoffVerdict.normal); // 2.8
      expect(l(25.6).verdict, CutoffVerdict.high); // 3.2
      expect(l(20.0).deepDischargeWarning, isFalse);
    });
    test('bands come from chemistry.csv', () {
      final t = ChemistryData.fromCsv(
          'chemistry,max_wh_per_kg,ref_wh_per_kg_low,ref_wh_per_kg_high,dod_max,test_target,cycle_life,cycle_dod,calendar_years,temp_halving_c,dod_scaling,earliest_test_day,cutoff_low_v,cutoff_high_v,cutoff_units_per_12v\n'
          'gel,45,30,40,0.5,0.7,500,0.5,10,8,0.5:1.0,14,10.5,11.0,1\n');
      expect(
          cutoffCheck(switchOffV: 20.8, bankV: 24, chemistry: Chemistry.gel, table: t)
              .verdict,
          CutoffVerdict.low);
      expect(t['gel']!.earliestTestDay, 14);
    });
  });

  group('When a test counts', () {
    final twoYearsAgo = DateTime(2025, 3, 1);
    SystemProfile imported(Chemistry chem) => workedProfile().copyWith(
        battery: workedProfile().battery.copyWith(chemistry: chem, installDate: twoYearsAgo),
        importedAt: DateTime(2027, 3, 1, 10));

    test('installer QR import on 1 March: lead-acid test on 5 March is early, valid from 15 March', () {
      final t = testTiming(imported(Chemistry.gel), DateTime(2027, 3, 5, 20));
      expect(t.early, isTrue);
      expect(t.validFrom, DateTime(2027, 3, 15));
      expect(testTiming(imported(Chemistry.gel), DateTime(2027, 3, 15, 20)).early, isFalse);
    });

    test('LiFePO4 imported the same day can be tested validly on 3 March', () {
      expect(testTiming(imported(Chemistry.lifepo4), DateTime(2027, 3, 3, 20)).early, isFalse);
      expect(testTiming(imported(Chemistry.lifepo4), DateTime(2027, 3, 2, 20)).early, isTrue);
    });

    test('family-entered system with install date two years ago: valid immediately', () {
      final p = workedProfile().copyWith(
          battery: workedProfile().battery.copyWith(installDate: twoYearsAgo),
          batteryAddedAt: DateTime(2027, 3, 1));
      expect(testTiming(p, DateTime(2027, 3, 1, 20)).early, isFalse);
    });

    test('no typed date: counts from the day the battery was first added', () {
      final p = workedProfile().copyWith(batteryAddedAt: DateTime(2027, 3, 1));
      expect(testTiming(p, DateTime(2027, 3, 10)).early, isTrue);
    });

    test('an early test leaves battery_health unchanged', () {
      final bank = workedProfile().battery.copyWith(installDate: DateTime(2026, 1, 1));
      double h(List<BatteryTestRecord> tests) => estimateHealth(
              bank: bank,
              now: DateTime(2027, 3, 6),
              areaMeanTempC: (_) => 30,
              equivCyclesPerDay: 0.6,
              tests: tests)
          .health;
      final early = BatteryTestRecord(
          date: DateTime(2027, 3, 5), ratio: 0.55, outcome: 'muchLess',
          deliveredWh: 2376, hours: 5.35, early: true, validFrom: DateTime(2027, 3, 15));
      expect(h([early]), h(const []));
      final valid = BatteryTestRecord(
          date: DateTime(2027, 3, 5), ratio: 0.55, outcome: 'muchLess',
          deliveredWh: 2376, hours: 5.35);
      expect(h([valid]), lessThan(0.56));
    });

    test('inconclusive tests never replace battery_health', () {
      final r = BatteryTestRecord(
          date: DateTime(2027, 3, 5), ratio: 0.3, outcome: 'inconclusive', deliveredWh: 1000, hours: 2);
      expect(r.counts, isFalse);
    });

    test('record JSON round trip keeps the new fields (NaN ratio too)', () {
      final r = BatteryTestRecord(
          date: DateTime(2027, 3, 5), ratio: double.nan, outcome: 'inconclusive',
          deliveredWh: 1, hours: 1, early: true, validFrom: DateTime(2027, 3, 15),
          cutoff: 'low', switchOffV: 19.6, loadSource: 'labels');
      final b = BatteryTestRecord.fromJson(r.toJson());
      expect(b.ratio.isNaN, isTrue);
      expect([b.early, b.cutoff, b.switchOffV, b.loadSource, b.validFrom],
          [true, 'low', 19.6, 'labels', DateTime(2027, 3, 15)]);
    });
  });
}
