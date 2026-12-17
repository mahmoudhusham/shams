import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'services.dart';

/// On-device SQLite storage (sqflite).
///
/// Tables: profiles, panels, batteries, inverters, devices, battery_tests,
/// daily_logs, forecast_cache, and kv (settings, active profile, a running
/// battery test, the share queue, …).
///
/// It implements [KeyValueStore] so the app state keeps one simple storage
/// interface: the `profiles` key is split into the per-entity tables on write
/// and rebuilt on read, and `forecast:*` keys go to `forecast_cache`.
class SqliteStore implements KeyValueStore {
  final Database db;
  SqliteStore(this.db);

  static const version = 1;

  static Future<SqliteStore> open(DatabaseFactory factory, String path) async {
    final db = await factory.openDatabase(path,
        options: OpenDatabaseOptions(
          version: version,
          onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
          onCreate: (db, _) => createSchema(db),
        ));
    return SqliteStore(db);
  }

  static Future<void> createSchema(DatabaseExecutor db) async {
    const tables = [
      'CREATE TABLE kv (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
      'CREATE TABLE profiles (id TEXT PRIMARY KEY, position INTEGER NOT NULL, name TEXT NOT NULL, '
          'area_id TEXT, imported_at TEXT, battery_added_at TEXT, extra TEXT NOT NULL)',
      'CREATE TABLE panels (profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE, '
          'position INTEGER NOT NULL, count INTEGER, pmax_w REAL, facing TEXT, data TEXT NOT NULL, '
          'PRIMARY KEY (profile_id, position))',
      'CREATE TABLE batteries (profile_id TEXT PRIMARY KEY REFERENCES profiles(id) ON DELETE CASCADE, '
          'chemistry TEXT, unit_v REAL, unit_ah REAL, unit_count INTEGER, install_date TEXT, data TEXT NOT NULL)',
      'CREATE TABLE inverters (profile_id TEXT PRIMARY KEY REFERENCES profiles(id) ON DELETE CASCADE, '
          'data TEXT NOT NULL)',
      'CREATE TABLE devices (profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE, '
          'position INTEGER NOT NULL, kind TEXT, watts REAL, qty INTEGER, data TEXT NOT NULL, '
          'PRIMARY KEY (profile_id, position))',
      'CREATE TABLE battery_tests (profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE, '
          'position INTEGER NOT NULL, date TEXT NOT NULL, ratio REAL, outcome TEXT, early INTEGER, '
          'data TEXT NOT NULL, PRIMARY KEY (profile_id, position))',
      'CREATE TABLE daily_logs (profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE, '
          'date TEXT NOT NULL, actual_kwh REAL, predicted_kwh REAL, data TEXT NOT NULL, '
          'PRIMARY KEY (profile_id, date))',
      'CREATE TABLE forecast_cache (key TEXT PRIMARY KEY, fetched_at TEXT, data TEXT NOT NULL)',
    ];
    for (final t in tables) {
      await db.execute(t);
    }
  }

  // ------------------------------------------------------------ KeyValueStore
  @override
  Future<String?> read(String key) async {
    if (key == 'profiles') return _readProfiles();
    if (key.startsWith('forecast:')) {
      final r = await db.query('forecast_cache', where: 'key = ?', whereArgs: [key]);
      return r.isEmpty ? null : r.first['data'] as String;
    }
    final r = await db.query('kv', where: 'key = ?', whereArgs: [key]);
    return r.isEmpty ? null : r.first['value'] as String;
  }

  @override
  Future<void> write(String key, String value) async {
    if (key == 'profiles') return _writeProfiles(value);
    if (key.startsWith('forecast:')) {
      String? fetched;
      try {
        final m = jsonDecode(value) as Map;
        fetched = (m['generated_at'] ?? m['fetched_at']) as String?;
      } catch (_) {}
      await db.insert('forecast_cache', {'key': key, 'fetched_at': fetched, 'data': value},
          conflictAlgorithm: ConflictAlgorithm.replace);
      return;
    }
    await db.insert('kv', {'key': key, 'value': value},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> remove(String key) async {
    if (key == 'profiles') {
      await db.delete('profiles');
    } else if (key.startsWith('forecast:')) {
      await db.delete('forecast_cache', where: 'key = ?', whereArgs: [key]);
    } else {
      await db.delete('kv', where: 'key = ?', whereArgs: [key]);
    }
  }

  // ------------------------------------------------------------ profiles
  static const _split = {'panels', 'battery', 'inverter', 'devices', 'batteryTests', 'dailyLogs'};

  Future<void> _writeProfiles(String value) async {
    final list = (jsonDecode(value) as List).cast<Map>();
    await db.transaction((tx) async {
      await tx.delete('profiles'); // cascades to the child tables
      for (var i = 0; i < list.length; i++) {
        final p = Map<String, dynamic>.from(list[i]);
        final id = p['id'] as String;
        await tx.insert('profiles', {
          'id': id,
          'position': i,
          'name': p['name'] ?? 'Home',
          'area_id': p['areaId'],
          'imported_at': p['importedAt'],
          'battery_added_at': p['batteryAddedAt'],
          'extra': jsonEncode({
            for (final e in p.entries)
              if (!_split.contains(e.key)) e.key: e.value
          }),
        });
        final panels = (p['panels'] as List?) ?? const [];
        for (var k = 0; k < panels.length; k++) {
          final g = Map<String, dynamic>.from(panels[k] as Map);
          await tx.insert('panels', {
            'profile_id': id,
            'position': k,
            'count': g['count'],
            'pmax_w': g['pmaxW'],
            'facing': g['facing'],
            'data': jsonEncode(g),
          });
        }
        final b = Map<String, dynamic>.from((p['battery'] as Map?) ?? const {});
        await tx.insert('batteries', {
          'profile_id': id,
          'chemistry': b['chemistry'],
          'unit_v': b['unitV'],
          'unit_ah': b['unitAh'],
          'unit_count': b['unitCount'],
          'install_date': b['installDate'],
          'data': jsonEncode(b),
        });
        await tx.insert('inverters',
            {'profile_id': id, 'data': jsonEncode(p['inverter'] ?? const {})});
        final devices = (p['devices'] as List?) ?? const [];
        for (var k = 0; k < devices.length; k++) {
          final d = Map<String, dynamic>.from(devices[k] as Map);
          await tx.insert('devices', {
            'profile_id': id,
            'position': k,
            'kind': d['kind'],
            'watts': d['watts'],
            'qty': d['qty'],
            'data': jsonEncode(d),
          });
        }
        final tests = (p['batteryTests'] as List?) ?? const [];
        for (var k = 0; k < tests.length; k++) {
          final t = Map<String, dynamic>.from(tests[k] as Map);
          await tx.insert('battery_tests', {
            'profile_id': id,
            'position': k,
            'date': t['date'],
            'ratio': t['ratio'],
            'outcome': t['outcome'],
            'early': t['early'] == true ? 1 : 0,
            'data': jsonEncode(t),
          });
        }
        for (final l in (p['dailyLogs'] as List?) ?? const []) {
          final m = Map<String, dynamic>.from(l as Map);
          await tx.insert(
              'daily_logs',
              {
                'profile_id': id,
                'date': m['date'],
                'actual_kwh': m['actualKWh'],
                'predicted_kwh': m['predictedKWh'],
                'data': jsonEncode(m),
              },
              conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }
    });
  }

  Future<String?> _readProfiles() async {
    final rows = await db.query('profiles', orderBy: 'position');
    if (rows.isEmpty) return null;
    Future<List<Object?>> children(String table, String id, String order) async => [
          for (final r in await db.query(table,
              where: 'profile_id = ?', whereArgs: [id], orderBy: order))
            jsonDecode(r['data'] as String)
        ];
    final out = <Map<String, dynamic>>[];
    for (final r in rows) {
      final id = r['id'] as String;
      final p = Map<String, dynamic>.from(jsonDecode(r['extra'] as String) as Map);
      final b = await db.query('batteries', where: 'profile_id = ?', whereArgs: [id]);
      final inv = await db.query('inverters', where: 'profile_id = ?', whereArgs: [id]);
      p
        ..['panels'] = await children('panels', id, 'position')
        ..['battery'] = b.isEmpty ? <String, dynamic>{} : jsonDecode(b.first['data'] as String)
        ..['inverter'] = inv.isEmpty ? <String, dynamic>{} : jsonDecode(inv.first['data'] as String)
        ..['devices'] = await children('devices', id, 'position')
        ..['batteryTests'] = await children('battery_tests', id, 'position')
        ..['dailyLogs'] = await children('daily_logs', id, 'date');
      out.add(p);
    }
    return jsonEncode(out);
  }

  // ------------------------------------------------------------ migration
  /// One-time copy from the old key-value store (SharedPreferences) so
  /// phones that ran an earlier build keep their systems. Returns the number
  /// of keys copied. The old values are removed afterwards.
  Future<int> migrateFrom(Map<String, String> old,
      {Future<void> Function(String key)? removeOld}) async {
    if (await read('migrated_from_prefs') != null) return 0;
    var n = 0;
    // Profiles first so the child tables exist before anything refers to them.
    final keys = old.keys.toList()..sort((a, b) => a == 'profiles' ? -1 : b == 'profiles' ? 1 : 0);
    for (final k in keys) {
      await write(k, old[k]!);
      n++;
    }
    await write('migrated_from_prefs', DateTime.now().toIso8601String());
    if (removeOld != null) {
      for (final k in keys) {
        await removeOld(k);
      }
    }
    return n;
  }
}
