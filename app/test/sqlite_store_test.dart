import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shams/services/sqlite_store.dart';
import 'package:shams_engine/shams_engine.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers.dart';

void main() {
  sqfliteFfiInit();
  Future<SqliteStore> mem() => SqliteStore.open(databaseFactoryFfi, inMemoryDatabasePath);

  test('profiles are stored in per-entity tables and read back unchanged', () async {
    final s = await mem();
    final p = workedProfile().copyWith(
      batteryTests: [
        BatteryTestRecord(date: DateTime(2026, 12, 1), ratio: 0.55, outcome: 'muchLess',
            deliveredWh: 2376, hours: 5.35, cutoff: 'normal', switchOffV: 21),
      ],
      dailyLogs: [DailyLog(date: DateTime(2026, 12, 2), actualKWh: 8, predictedKWh: 9)],
      importedAt: DateTime(2026, 11, 30),
    );
    final other = workedProfile().copyWith(name: 'Shop');
    final json = jsonEncode([p.toJson(), {...other.toJson(), 'id': 'shop'}]);
    await s.write('profiles', json);
    expect((await s.db.query('panels')).length, 2);
    expect((await s.db.query('devices')).length, 12);
    expect((await s.db.query('battery_tests')).single['ratio'], 0.55);
    expect((await s.db.query('daily_logs')).single['actual_kwh'], 8);
    expect((await s.db.query('batteries', where: "profile_id='home'")).single['unit_ah'], 200);
    final back = jsonDecode((await s.read('profiles'))!) as List;
    expect(back.length, 2);
    expect(jsonEncode(SystemProfile.fromJson(back.first as Map<String, dynamic>).toJson()),
        jsonEncode(p.toJson()));
    // Rewriting with one profile removes the other and its children.
    await s.write('profiles', jsonEncode([p.toJson()]));
    expect((await s.db.query('devices')).length, 6);
    await s.db.close();
  });

  test('forecast cache and settings use their own tables', () async {
    final s = await mem();
    await s.write('forecast:omdurman', jsonEncode(forecastJson()));
    await s.write('settings', '{"lang":"ar"}');
    expect((await s.db.query('forecast_cache')).single['fetched_at'], isNotNull);
    expect(await s.read('settings'), '{"lang":"ar"}');
    await s.remove('settings');
    expect(await s.read('settings'), isNull);
    expect(await s.read('nothing'), isNull);
    await s.db.close();
  });

  test('one-time migration from the old key-value store', () async {
    final s = await mem();
    final removed = <String>[];
    final old = {
      'settings': '{"lang":"en"}',
      'profiles': jsonEncode([workedProfile().toJson()]),
      'activeProfile': 'home',
    };
    expect(await s.migrateFrom(old, removeOld: (k) async => removed.add(k)), 3);
    expect(removed.toSet(), old.keys.toSet());
    expect(await s.read('activeProfile'), 'home');
    expect(jsonDecode((await s.read('profiles'))!), hasLength(1));
    expect(await s.migrateFrom(old), 0); // only once
    await s.db.close();
  });
}
