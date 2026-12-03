import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shams_engine/shams_engine.dart';

import '../services/services.dart';
import 'app_data.dart';

enum ThemeChoice { auto, light, dark }

class Settings {
  final String lang; // 'ar' | 'en'
  final ThemeChoice theme;
  final bool largeText;
  final bool notifications;
  final bool dailyLogPrompt;
  final EngineConstants constants;
  const Settings({
    this.lang = 'ar',
    this.theme = ThemeChoice.auto,
    this.largeText = false,
    this.notifications = true,
    this.dailyLogPrompt = true,
    this.constants = EngineConstants.defaults,
  });

  Settings copyWith({
    String? lang,
    ThemeChoice? theme,
    bool? largeText,
    bool? notifications,
    bool? dailyLogPrompt,
    EngineConstants? constants,
  }) =>
      Settings(
        lang: lang ?? this.lang,
        theme: theme ?? this.theme,
        largeText: largeText ?? this.largeText,
        notifications: notifications ?? this.notifications,
        dailyLogPrompt: dailyLogPrompt ?? this.dailyLogPrompt,
        constants: constants ?? this.constants,
      );

  Map<String, dynamic> toJson() => {
        'lang': lang,
        'theme': theme.name,
        'largeText': largeText,
        'notifications': notifications,
        'dailyLogPrompt': dailyLogPrompt,
        'constants': constants.toJson(),
      };

  factory Settings.fromJson(Map<String, dynamic> j) => Settings(
        lang: j['lang'] as String? ?? 'ar',
        theme: ThemeChoice.values.firstWhere((t) => t.name == j['theme'],
            orElse: () => ThemeChoice.auto),
        largeText: j['largeText'] == true,
        notifications: j['notifications'] != false,
        dailyLogPrompt: j['dailyLogPrompt'] != false,
        constants: j['constants'] == null
            ? EngineConstants.defaults
            : EngineConstants.fromJson(Map<String, dynamic>.from(j['constants'] as Map)),
      );
}

/// A running one-night battery test.
class BatteryTestSession {
  final DateTime start;
  final double labelWh;
  final Chemistry chemistry;
  final List<LoadReading> readings;
  final bool lowAccuracy;
  final DateTime? remindAt;
  const BatteryTestSession({
    required this.start,
    required this.labelWh,
    required this.chemistry,
    required this.readings,
    this.lowAccuracy = false,
    this.remindAt,
  });

  BatteryTestSession copyWith({List<LoadReading>? readings, DateTime? remindAt}) =>
      BatteryTestSession(
        start: start,
        labelWh: labelWh,
        chemistry: chemistry,
        readings: readings ?? this.readings,
        lowAccuracy: lowAccuracy,
        remindAt: remindAt ?? this.remindAt,
      );

  Map<String, dynamic> toJson() => {
        'start': start.toIso8601String(),
        'labelWh': labelWh,
        'chemistry': chemistry.name,
        'readings': [
          for (final r in readings) {'at': r.at.toIso8601String(), 'w': r.watts}
        ],
        'lowAccuracy': lowAccuracy,
        'remindAt': remindAt?.toIso8601String(),
      };

  factory BatteryTestSession.fromJson(Map<String, dynamic> j) => BatteryTestSession(
        start: DateTime.parse(j['start'] as String),
        labelWh: (j['labelWh'] as num).toDouble(),
        chemistry: Chemistry.values.firstWhere((c) => c.name == j['chemistry'],
            orElse: () => Chemistry.unknown),
        readings: [
          for (final r in j['readings'] as List)
            LoadReading(DateTime.parse(r['at'] as String), (r['w'] as num).toDouble())
        ],
        lowAccuracy: j['lowAccuracy'] == true,
        remindAt: j['remindAt'] == null ? null : DateTime.parse(j['remindAt'] as String),
      );
}

/// Device templates for Quick Start.
class DeviceTemplate {
  final String id;
  final List<(String applianceId, int qty, TimeBlock block, double hours)> items;
  const DeviceTemplate(this.id, this.items);
}

const kTemplates = [
  DeviceTemplate('typicalHome', [
    ('fridge', 1, TimeBlock.allDay, 24),
    ('ceiling_fan', 2, TimeBlock.night, 8),
    ('led', 5, TimeBlock.evening, 5),
    ('tv', 1, TimeBlock.evening, 4),
    ('phone_charger', 4, TimeBlock.afternoon, 2),
  ]),
  DeviceTemplate('smallHome', [
    ('ceiling_fan', 1, TimeBlock.night, 8),
    ('led', 3, TimeBlock.evening, 5),
    ('phone_charger', 2, TimeBlock.afternoon, 2),
  ]),
  DeviceTemplate('shop', [
    ('shop_fridge', 1, TimeBlock.allDay, 24),
    ('led', 4, TimeBlock.evening, 4),
    ('stand_fan', 1, TimeBlock.afternoon, 6),
    ('phone_charger', 2, TimeBlock.afternoon, 3),
  ]),
];

class AppState extends ChangeNotifier {
  final Services services;
  final AppData data;

  Settings _settings = const Settings();
  List<SystemProfile> _profiles = [];
  String? _activeId;
  Forecast? _forecast;
  bool _forecastCached = false;
  bool _online = false;
  BatteryTestSession? _test;
  HomePlan? _plan;
  bool _dirty = true;
  /// Times of notifications shown (past) or scheduled (future).
  Set<DateTime> _notifiedDays = {};
  Timer? _themeTimer;

  AppState(this.services, this.data);

  // ------------------------------------------------------------ getters
  Settings get settings => _settings;
  List<SystemProfile> get profiles => List.unmodifiable(_profiles);
  SystemProfile? get profile {
    for (final p in _profiles) {
      if (p.id == _activeId) return p;
    }
    return _profiles.isEmpty ? null : _profiles.first;
  }

  bool get onboarded => profile?.areaId != null;
  Forecast? get forecast => _forecast;
  bool get forecastCached => _forecastCached;
  bool get online => _online;
  BatteryTestSession? get batteryTest => _test;
  DateTime now() => services.clock.now();
  Area? get area => data.area(profile?.areaId);
  Climatology? get climatology =>
      profile?.areaId == null ? null : data.climatology[profile!.areaId];
  Locale get locale => Locale(_settings.lang);
  bool get isArabic => _settings.lang == 'ar';

  /// Dark after sunset by default.
  bool get isNight {
    final a = area;
    final t = now();
    final s = sunTimes(a?.lat ?? 15.6, a?.lon ?? 32.5, t);
    final h = t.hour + t.minute / 60;
    return h >= s.sunsetHour || h < s.sunriseHour;
  }

  ThemeMode get themeMode => switch (_settings.theme) {
        ThemeChoice.light => ThemeMode.light,
        ThemeChoice.dark => ThemeMode.dark,
        ThemeChoice.auto => isNight ? ThemeMode.dark : ThemeMode.light,
      };

  HomePlan? get plan {
    final p = profile;
    if (p == null || p.areaId == null) return null;
    if (_dirty || _plan == null) {
      _plan = buildPlan(PlanInputs(
        profile: p,
        now: now(),
        climatology: climatology,
        forecast: _forecast,
        forecastIsCached: _forecastCached,
        aodNormals: data.aodNormals,
        c: _settings.constants,
        prior: data.prior,
        chemistry: data.chemistry,
      ));
      _dirty = false;
    }
    return _plan;
  }

  // ------------------------------------------------------------ load/save
  Future<void> load() async {
    final s = await services.store.read('settings');
    if (s != null) _settings = Settings.fromJson(jsonDecode(s) as Map<String, dynamic>);
    final p = await services.store.read('profiles');
    if (p != null) {
      _profiles = [
        for (final e in jsonDecode(p) as List)
          SystemProfile.fromJson(Map<String, dynamic>.from(e as Map))
      ];
    }
    _activeId = await services.store.read('activeProfile');
    final t = await services.store.read('batteryTest');
    if (t != null) {
      _test = BatteryTestSession.fromJson(jsonDecode(t) as Map<String, dynamic>);
    }
    final n = await services.store.read('notifiedDays');
    if (n != null) {
      _notifiedDays = {for (final d in jsonDecode(n) as List) DateTime.parse(d as String)};
    }
    await _loadCachedForecast();
    _themeTimer?.cancel();
    _themeTimer = Timer.periodic(const Duration(minutes: 5), (_) => notifyListeners());
    notifyListeners();
  }

  @override
  void dispose() {
    _themeTimer?.cancel();
    super.dispose();
  }

  Future<void> _saveProfiles() async {
    await services.store.write('profiles', jsonEncode([for (final p in _profiles) p.toJson()]));
    if (_activeId != null) await services.store.write('activeProfile', _activeId!);
  }

  Future<void> _saveSettings() =>
      services.store.write('settings', jsonEncode(_settings.toJson()));

  void _changed() {
    _dirty = true;
    notifyListeners();
  }

  // ------------------------------------------------------------ settings
  Future<void> updateSettings(Settings s) async {
    _settings = s;
    _changed();
    await _saveSettings();
  }

  // ------------------------------------------------------------ profiles
  Future<void> saveProfile(SystemProfile p) async {
    final i = _profiles.indexWhere((e) => e.id == p.id);
    if (i >= 0) {
      // Keep what-if toggles across edits.
      _profiles[i] = p;
    } else {
      _profiles.add(p);
    }
    _activeId = p.id;
    _changed();
    await _saveProfiles();
  }

  Future<void> update(SystemProfile Function(SystemProfile) f) async {
    final p = profile;
    if (p == null) return;
    await saveProfile(f(p));
  }

  Future<void> switchProfile(String id) async {
    final oldKey = _forecastKey;
    _activeId = id;
    if (_forecastKey != oldKey) {
      _forecast = null;
      await _loadCachedForecast();
    }
    _changed();
    await _saveProfiles();
    unawaited(refreshForecast());
  }

  Future<void> deleteProfile(String id) async {
    _profiles.removeWhere((p) => p.id == id);
    if (_activeId == id) _activeId = _profiles.isEmpty ? null : _profiles.first.id;
    _changed();
    await _saveProfiles();
  }

  String newProfileId() => 'p${now().microsecondsSinceEpoch}';

  /// Build devices from a template.
  List<Device> templateDevices(String templateId) {
    final t = kTemplates.firstWhere((t) => t.id == templateId);
    return [
      for (final (id, qty, block, hours) in t.items)
        if (data.appliance(id) case final a?)
          Device(
            id: '${id}_${now().microsecondsSinceEpoch % 100000}',
            kind: a.id,
            watts: a.watts,
            qty: qty,
            block: block,
            hours: hours,
            duty: a.isFridge ? null : (a.duty < 1 ? a.duty : null),
            isFridge: a.isFridge,
            isMotor: a.isMotor,
          )
    ];
  }

  Device deviceFromAppliance(Appliance a, {int qty = 1}) => Device(
        id: '${a.id}_${now().microsecondsSinceEpoch % 1000000}',
        kind: a.id,
        watts: a.watts,
        qty: qty,
        block: a.isFridge ? TimeBlock.allDay : TimeBlock.evening,
        hours: a.isFridge ? 24 : 3,
        duty: a.isFridge ? null : (a.duty < 1 ? a.duty : null),
        isFridge: a.isFridge,
        isMotor: a.isMotor,
      );

  // ------------------------------------------------------------ what-if
  void setDeviceOn(String deviceId, bool on) {
    final p = profile;
    if (p == null) return;
    _replaceInMemory(p.copyWith(devices: [
      for (final d in p.devices) d.id == deviceId ? d.copyWith(on: on) : d
    ]));
  }

  void setDeviceWhatIfQty(String deviceId, int? qty) {
    final p = profile;
    if (p == null) return;
    _replaceInMemory(p.copyWith(devices: [
      for (final d in p.devices)
        d.id == deviceId
            ? (qty == null || qty == d.qty ? d.copyWith(clearWhatIf: true) : d.copyWith(whatIfQty: qty))
            : d
    ]));
  }

  void resetWhatIf() {
    final p = profile;
    if (p == null) return;
    _replaceInMemory(p.copyWith(devices: [
      for (final d in p.devices) d.copyWith(on: true, clearWhatIf: true)
    ]));
  }

  bool get whatIfActive =>
      profile?.devices.any((d) => !d.on || d.whatIfQty != null) ?? false;

  void _replaceInMemory(SystemProfile p) {
    final i = _profiles.indexWhere((e) => e.id == p.id);
    if (i >= 0) _profiles[i] = p;
    _changed();
  }

  // ------------------------------------------------------------ forecast
  String? get _forecastKey {
    final p = profile;
    if (p?.areaId == null) return null;
    final f = p!.panels.isEmpty ? Facing.unknown : p.panels.first.facing;
    return 'forecast:${p.areaId}:${f.forecastFacing.name}';
  }

  Future<void> _loadCachedForecast() async {
    final k = _forecastKey;
    if (k == null) return;
    final s = await services.store.read(k);
    if (s != null) {
      try {
        _forecast = Forecast.fromJson(jsonDecode(s) as Map<String, dynamic>);
        _forecastCached = true;
      } catch (_) {
        _forecast = null;
      }
    }
  }

  /// Pull the forecast from the backend (which caches Open-Meteo). Falls
  /// back to the last cached forecast, then to climatology.
  Future<void> refreshForecast() async {
    final p = profile;
    final k = _forecastKey;
    if (p == null || k == null) return;
    final facing = p.panels.isEmpty ? Facing.unknown : p.panels.first.facing;
    try {
      final f = await services.api.forecast(p.areaId!, facing);
      _forecast = f;
      _forecastCached = false;
      _online = true;
      await services.store.write(k, jsonEncode(_forecastToJson(f)));
    } catch (_) {
      _online = false;
      if (_forecast == null) await _loadCachedForecast();
      if (_forecast != null) _forecastCached = true;
    }
    _changed();
    unawaited(planNotifications());
  }

  Map<String, dynamic> _forecastToJson(Forecast f) => {
        'area': f.areaId,
        'facing': f.facing.name,
        'fetched_at': f.fetchedAt.toIso8601String(),
        'hours': [for (final h in f.hours) h.toJson()],
        'daily': [
          for (final e in f.sun.entries)
            {
              'date': e.key,
              'sunrise': _iso(e.key, e.value.sunriseHour),
              'sunset': _iso(e.key, e.value.sunsetHour),
            }
        ],
      };

  String _iso(String ymd, double h) {
    final d = DateTime.parse(ymd).add(Duration(minutes: (h * 60).round()));
    return d.toIso8601String();
  }

  // ------------------------------------------------------------ actions
  Future<void> markCleaned() async {
    final t = now();
    await update((p) => p.copyWith(
        cleanliness: const SoilingModel().cleaned(t)));
  }

  /// Daily log: user enters today's solar kWh from the inverter screen.
  Future<void> addDailyLog(double actualKWh) async {
    final pl = plan;
    final p = profile;
    if (pl == null || p == null) return;
    final today = DateTime(now().year, now().month, now().day);
    // Predicted solar for today (available PV, incl. what was wasted).
    final predicted = pl.day.hours
            .where((h) => h.time.day == today.day && h.time.month == today.month)
            .fold(0.0, (s, h) => s + h.pvAvailW + h.pvClippedW) /
        1000;
    final dust = pl.day.hours.isEmpty ? 1.0 : 1.0;
    final log = DailyLog(
        date: today, actualKWh: actualKWh, predictedKWh: predicted, skyDustFactor: dust);
    final logs = [...p.dailyLogs.where((l) => l.date != today), log];
    // Kalman update of panel cleanliness.
    final soil = SoilingModel(c: _settings.constants);
    final cs = soil.measure(pl.cleanliness, log.ratio, correction: pl.correction);
    await saveProfile(p.copyWith(dailyLogs: logs, cleanliness: cs));
  }

  Future<void> startBatteryTest(BatteryTestSession s) async {
    _test = s;
    await services.store.write('batteryTest', jsonEncode(s.toJson()));
    if (s.remindAt != null) {
      // The user asked for this alarm — allowed in quiet hours.
      await services.notifier.schedule(
          9001, s.remindAt!, _t('test.alarmTitle'), _t('test.alarmBody'), alarm: true);
    }
    // Optional silent reading reminders every 60 min (max 10).
    for (var i = 1; i <= 10; i++) {
      final at = s.start.add(Duration(minutes: 60 * i));
      if (s.remindAt != null && at.isAfter(s.remindAt!)) break;
      await services.notifier.schedule(
          9100 + i, at, _t('test.readingTitle'), _t('test.readingBody'), silent: true);
    }
    notifyListeners();
  }

  Future<void> addTestReading(double w) async {
    final s = _test;
    if (s == null) return;
    _test = s.copyWith(readings: [...s.readings, LoadReading(now(), w)]);
    await services.store.write('batteryTest', jsonEncode(_test!.toJson()));
    notifyListeners();
  }

  Future<void> cancelBatteryTest() async {
    _test = null;
    await services.store.remove('batteryTest');
    await services.notifier.cancel(9001);
    for (var i = 1; i <= 10; i++) {
      await services.notifier.cancel(9100 + i);
    }
    notifyListeners();
  }

  Future<void> saveBatteryTestResult(BatteryTestResult r) async {
    final rec = BatteryTestRecord(
      date: now(),
      ratio: r.ratio,
      outcome: r.outcome.name,
      deliveredWh: r.deliveredWh,
      hours: r.hours,
    );
    await update((p) => p.copyWith(batteryTests: [...p.batteryTests, rec]));
    await cancelBatteryTest();
  }

  // ------------------------------------------------------------ notifications
  /// Simple translation hook for notification text (set by the UI layer).
  String Function(String key)? translate;
  String _t(String k) => translate?.call(k) ?? k;

  Future<void> planNotifications() async {
    if (!_settings.notifications) return;
    final pl = plan;
    if (pl == null) return;
    final t = now();
    final today = DateTime(t.year, t.month, t.day);
    final candidates = <NoteCandidate>[];
    if (pl.tomorrow.dustStorm) {
      candidates.add(NoteCandidate(NoteKind.stormAlert, _soon(t, 17)));
    }
    if (pl.tomorrow.strongWind) {
      candidates.add(NoteCandidate(NoteKind.windAlert, _soon(t, 17)));
    }
    if (pl.warnings.any((w) => w.kind == WarningKind.cleanPanels || w.kind == WarningKind.driftClean)) {
      candidates.add(NoteCandidate(NoteKind.cleanPanels, _soon(t, 9)));
    }
    if (pl.health.retestDue) {
      candidates.add(NoteCandidate(NoteKind.batteryRetest, _soon(t, 10)));
    }
    if (_settings.dailyLogPrompt) {
      final sunset = pl.sunset.isAfter(t) ? pl.sunset : pl.sunset.add(const Duration(days: 1));
      candidates.add(NoteCandidate(NoteKind.dailyLog, sunset));
    }
    // Days on which a notification was already shown (scheduled time passed).
    final shownDays = {
      for (final d in _notifiedDays)
        if (!d.isAfter(t)) DateTime(d.year, d.month, d.day)
    };
    final chosen = selectNotifications(candidates, alreadySentOn: shownDays);
    for (final k in NoteKind.values) {
      if (k == NoteKind.batteryTestEnd || k == NoteKind.batteryTestReading) continue;
      await services.notifier.cancel(100 + k.index);
    }
    for (final c in chosen) {
      final (title, body) = switch (c.kind) {
        NoteKind.stormAlert => (
            _t('note.stormTitle'),
            _t('note.stormBody').replaceAll('{pct}', pl.tomorrow.dustReductionPct.round().toString())
          ),
        NoteKind.windAlert => (_t('note.windTitle'), _t('note.windBody')),
        NoteKind.cleanPanels => (_t('note.cleanTitle'), _t('note.cleanBody')),
        NoteKind.batteryRetest => (_t('note.retestTitle'), _t('note.retestBody')),
        NoteKind.dailyLog => (_t('note.logTitle'), _t('note.logBody')),
        _ => ('', ''),
      };
      await services.notifier.schedule(100 + c.kind.index, c.at, title, body);
    }
    // Keep shown times (past) and the newly scheduled ones (future).
    _notifiedDays = {
      for (final d in _notifiedDays)
        if (!d.isAfter(t) && d.isAfter(today.subtract(const Duration(days: 7)))) d,
      for (final c in chosen) c.at,
    };
    await services.store.write(
        'notifiedDays', jsonEncode([for (final d in _notifiedDays) d.toIso8601String()]));
  }

  DateTime _soon(DateTime t, int hour) {
    final at = DateTime(t.year, t.month, t.day, hour);
    return at.isAfter(t) ? at : t.add(const Duration(minutes: 1));
  }
}
