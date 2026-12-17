import 'dart:convert';
import 'dart:io';

import 'package:shams_engine/shams_engine.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

void main() {
  final clim = Climatology.fromJson(
      jsonDecode(File('../../data/climatology/omdurman.json').readAsStringSync()) as Map<String, dynamic>);

  group('Handover report — worked example', () {
    final r = buildSystemReport(profile: workedProfile(), climatology: clim, now: DateTime(2026, 12, 3, 12));

    test('lists every check, in a fixed order', () {
      expect(r.checks.map((c) => c.id).toList(), kReportCheckIds);
    });
    test('weight flag included (58.5 Wh/kg > 45)', () {
      expect(r.check('weight').status, CheckStatus.warning);
      expect(r.check('weight').detail!.value, closeTo(58.5, 0.05));
    });
    test('skipped inputs show "not checked", never a pass', () {
      expect(r.check('labelConsistency').status, CheckStatus.notChecked); // no printed Wh
      expect(r.check('noonPanelCheck').status, CheckStatus.notChecked); // not done
      expect(r.check('chargeCurrent').status, CheckStatus.notChecked); // no controller max
    });
    test('sizing and safety match the family app', () {
      expect(r.check('sizingPanels').status, CheckStatus.ok);
      expect(r.check('sizingBattery').status, CheckStatus.warning);
      expect(r.check('overVoltage').status, CheckStatus.stop);
      expect(r.check('bankMismatch').status, CheckStatus.ok);
    });
    test('the check list cannot be edited', () {
      expect(() => r.checks.removeAt(0), throwsUnsupportedError);
      expect(() => r.checks[0] = const ReportCheck('weight', CheckStatus.ok), throwsUnsupportedError);
    });
    test('an empty system: every check still listed, none passes', () {
      final e = buildSystemReport(
          profile: const SystemProfile(id: 'x', name: 'x'), climatology: clim, now: DateTime(2026, 12, 3));
      expect(e.checks.map((c) => c.id).toList(), kReportCheckIds);
      for (final id in ['labelConsistency', 'weight', 'sizingPanels', 'sizingBattery', 'overVoltage', 'overload', 'surge', 'noonPanelCheck']) {
        expect(e.check(id).status, CheckStatus.notChecked, reason: id);
      }
    });
  });

  group('System QR', () {
    test('round trip gives the same system; no name, tests or IDs travel', () {
      final p = workedProfile().copyWith(
        name: 'Customer Ahmed 0912345678',
        batteryTests: [
          BatteryTestRecord(date: DateTime(2026, 1, 1), ratio: 0.9, outcome: 'consistent', deliveredWh: 1, hours: 1)
        ],
      );
      final code = encodeSystemQr(p);
      expect(code, startsWith(kSystemQrPrefix));
      expect(code.length, lessThan(1500)); // fits one QR code
      final back = decodeSystemQr(code, id: 'home', name: 'Home', importedAt: DateTime(2027, 3, 1));
      Map<String, dynamic> core(SystemProfile x) =>
          {for (final k in ['areaId', 'panels', 'battery', 'inverter', 'devices', 'grid']) k: x.toJson()[k]};
      expect(jsonEncode(core(back)), jsonEncode(core(p)));
      expect(back.name, 'Home');
      expect(back.batteryTests, isEmpty);
      expect(back.importedAt, DateTime(2027, 3, 1));
      expect(utf8.decode(ZLibCodecLike.inflate(code)), isNot(contains('Ahmed')));
    });

    test('not a Shams code / damaged code', () {
      expect(() => decodeSystemQr('hello', id: 'a', name: 'a', importedAt: DateTime(2027)),
          throwsA(isA<SystemQrException>()));
      expect(() => decodeSystemQr('${kSystemQrPrefix}AAAA', id: 'a', name: 'a', importedAt: DateTime(2027)),
          throwsA(isA<SystemQrException>()));
    });
  });
}

class ZLibCodecLike {
  static List<int> inflate(String code) {
    var b64 = code.substring(kSystemQrPrefix.length);
    b64 = b64.padRight((b64.length + 3) ~/ 4 * 4, '=');
    return ZLibCodec().decode(base64Url.decode(b64));
  }
}
