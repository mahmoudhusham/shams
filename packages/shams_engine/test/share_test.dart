import 'dart:convert';
import 'dart:io';

import 'package:shams_engine/shams_engine.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

void main() {
  final areas = Area.fromCsv(File('../../data/areas.csv').readAsStringSync());
  Area area(String id) => areas.firstWhere((a) => a.id == id);
  final allow = jsonDecode(File('../../data/share_allowlist.json').readAsStringSync()) as Map;

  BatteryTestRecord rec({
    double ratio = 0.55,
    bool early = false,
    String cutoff = 'normal',
    String src = 'inverter',
    String outcome = 'muchLess',
  }) =>
      BatteryTestRecord(
          date: DateTime(2026, 12, 3, 20), ratio: ratio, outcome: outcome, deliveredWh: 2376,
          hours: 5.35, early: early, cutoff: cutoff, loadSource: src,
          chemistry: 'gel', bankV: 24, labelWh: 4800);

  Map<String, Object?>? build(BatteryTestRecord r, {String areaId = 'thawra', List<DateTime> sent = const []}) =>
      sharePayload(
        test: r,
        profile: workedProfile().copyWith(
            battery: workedProfile().battery.copyWith(installDate: DateTime(2024, 6, 1))),
        area: area(areaId),
        installId: '0123456789abcdef0123456789abcdef',
        appVersion: '1.1.0',
        systemKWp: 2.2,
        sentAt: sent,
      );

  test('payload has only allowlisted fields; constants mirror the allowlist file', () {
    final p = build(rec())!;
    expect(kShareRequired.toSet(), (allow['required'] as Map).keys.toSet());
    expect(kShareOptional.toSet(), (allow['optional'] as Map).keys.toSet());
    expect(kShareSafetyIds, (allow['enums'] as Map)['safety_warnings']);
    final allowed = {...kShareRequired, ...kShareOptional};
    expect(p.keys.toSet().difference(allowed), isEmpty);
    expect(p.keys.toSet().containsAll(kShareRequired), isTrue);
    // A field outside the allowlist makes the check fail.
    final bad = {...p, 'brand': 'X'};
    expect(bad.keys.toSet().difference(allowed), isNotEmpty);
  });

  test('an Omdurman neighbourhood is sent as "Omdurman"; rounding applied', () {
    final p = build(rec())!;
    expect([p['state'], p['city']], ['Khartoum', 'Omdurman']);
    expect(build(rec(), areaId: 'haj_yousif')!['city'], 'Bahri');
    expect(build(rec(), areaId: 'kassala')!['city'], 'Kassala');
    expect(p['label_wh'], 5000); // 4,800 → nearest 500
    expect(p['capacity_ratio'], 0.55);
    expect(p['system_kwp'], 2.0); // 2.2 → nearest 0.5
    expect(p['age_band'], '2-4');
    expect(p['location'], 'notSure');
    expect([p['month'], p['year']], [12, 2026]);
    expect(jsonEncode(p), isNot(contains('2026-12-03'))); // no exact dates
  });

  test('early, cutoff not normal, label watts and inconclusive tests are not sent', () {
    expect(build(rec(early: true)), isNull);
    expect(build(rec(cutoff: 'notChecked')), isNull);
    expect(build(rec(cutoff: 'low')), isNull);
    expect(build(rec(src: 'labels')), isNull);
    expect(build(rec(outcome: 'inconclusive')), isNull);
    expect(build(rec(src: 'meter')), isNotNull);
  });

  test('phone anomaly rules: a 4th test within 30 days is not sent; ratio 1.3 is excluded', () {
    final d = DateTime(2026, 12, 3);
    final three = [d.subtract(const Duration(days: 20)), d.subtract(const Duration(days: 10)), d];
    expect(shareEligibility(rec(), sentAt: three, now: d), ShareEligibility.rateLimited);
    expect(shareEligibility(rec(), sentAt: three.sublist(1), now: d), ShareEligibility.ok);
    expect(shareEligibility(rec(ratio: 1.3)), ShareEligibility.implausibleRatio);
    expect(build(rec(ratio: 1.3, outcome: 'consistent')), isNull);
  });

  test('age bands', () {
    final now = DateTime(2026, 12, 1);
    expect(ageBand(DateTime(2026, 6, 1), now), '<1');
    expect(ageBand(DateTime(2025, 6, 1), now), '1-2');
    expect(ageBand(DateTime(2023, 6, 1), now), '2-4');
    expect(ageBand(DateTime(2020, 6, 1), now), '4+');
  });
}
