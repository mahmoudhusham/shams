import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shams/app.dart';
import 'package:shams/services/services.dart';
import 'package:shams/state/app_data.dart';
import 'package:shams/state/app_state.dart';
import 'package:shams/state/installer_hook.dart';
import 'package:shams_engine/shams_engine.dart';

/// 3 December 2026, 19:00 local — after sunset, so tonight's plan is live.
final kTestNow = DateTime(2026, 12, 3, 19);

class FixedClock implements Clock {
  DateTime t;
  FixedClock(this.t);
  @override
  DateTime now() => t;
}

/// Forecast files reachable, serving a fixed area file.
class FakeApi implements ForecastApi {
  final Map<String, dynamic> file;
  int calls = 0;
  FakeApi(this.file);
  @override
  Future<Map<String, dynamic>> areaFile(String areaId) async {
    calls++;
    return file;
  }
}

AppData? _data;

/// Loads the bundled CSV/JSON assets once (real files, as on the phone).
Future<AppData> testData() async => _data ??= await AppData.load(rootBundle);

Services fakeServices(MemoryStore store, {ForecastApi? api, DateTime? now}) => Services(
      store: store,
      api: api ?? const OfflineApi(),
      speaker: SilentSpeaker(),
      sharer: NoopSharer(),
      scanner: NoScanner(),
      compass: NoCompass(),
      notifier: NoopNotifier(),
      clock: FixedClock(now ?? kTestNow),
    );

MemoryStore englishStore() => MemoryStore()
  ..data['settings'] = jsonEncode(const Settings(lang: 'en', theme: ThemeChoice.light).toJson());

/// Pumps the whole app (real MaterialApp, real screens) on a phone-sized
/// surface. Returns the state so tests can inspect it.
Future<AppState> pumpApp(WidgetTester tester,
    {MemoryStore? store, ForecastApi? api, InstallerModule? installer, DateTime? now}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.75;
  addTearDown(tester.view.reset);
  final st = store ?? englishStore();
  final data = await tester.runAsync(testData);
  final state = AppState(fakeServices(st, api: api, now: now), data!, installer: installer);
  await tester.runAsync(state.load);
  await tester.pumpWidget(ShamsApp(state: state));
  await tester.pumpAndSettle();
  return state;
}

/// Unmounts the tree and stops the theme timer so no timers leak.
Future<void> disposeApp(WidgetTester tester, AppState state) async {
  await tester.pumpWidget(const SizedBox());
  state.dispose();
}

/// The spec's worked example (Omdurman) as a saved profile.
SystemProfile workedProfile({BatteryLocation location = BatteryLocation.notSure, bool locationAnswered = false}) =>
    SystemProfile(
      id: 'home',
      name: 'Home',
      areaId: 'omdurman',
      panels: const [
        PanelGroup(count: 4, pmaxW: 550, facing: Facing.south, shade: Shade.none, ageYears: 0, vocV: 49.5, panelsInSeries: 4)
      ],
      battery: BatteryBank(
          chemistry: Chemistry.gel,
          unitV: 12,
          unitAh: 200,
          unitCount: 2,
          connection: BatteryConnection.series,
          weightKgPerUnit: 41,
          location: location,
          locationAnswered: locationAnswered),
      inverter: const Inverter(ratedW: 3000, surgeW: 6000, batteryV: 24, idleW: 35, maxPvV: 145),
      devices: const [
        Device(id: 'fridge', kind: 'fridge', watts: 150, qty: 1, block: TimeBlock.allDay, hours: 24, duty: 0.4, isFridge: true, isMotor: true),
        Device(id: 'fans', kind: 'ceiling_fan', watts: 75, qty: 2, block: TimeBlock.night, hours: 10),
        Device(id: 'leds', kind: 'led', watts: 9, qty: 5, block: TimeBlock.evening, hours: 6),
        Device(id: 'tv', kind: 'tv', watts: 80, qty: 1, block: TimeBlock.evening, hours: 4),
        Device(id: 'chargers', kind: 'phone_charger', watts: 10, qty: 4, block: TimeBlock.afternoon, hours: 2),
        Device(id: 'pump', kind: 'water_pump', watts: 750, qty: 1, block: TimeBlock.morning, hours: 0.5, isMotor: true),
      ],
      grid: const GridSupply(availability: GridAvailability.never),
    );

MemoryStore storeWith(SystemProfile p, {String lang = 'en'}) => MemoryStore()
  ..data['settings'] = jsonEncode(Settings(lang: lang, theme: ThemeChoice.light).toJson())
  ..data['profiles'] = jsonEncode([p.toJson()])
  ..data['activeProfile'] = p.id;

/// A plausible 4-day `forecast/omdurman.json` (as published by the forecast
/// workflow), generated [age] before kTestNow.
Map<String, dynamic> forecastJson({Duration age = const Duration(hours: 3)}) {
  final d0 = DateTime(kTestNow.year, kTestNow.month, kTestNow.day - 1);
  return {
    'area': 'omdurman',
    'generated_at': kTestNow.subtract(age).toUtc().toIso8601String(),
    'timezone': 'Africa/Khartoum',
    'hours': [
      for (var i = 0; i < 96; i++)
        {
          'time': d0.add(Duration(hours: i)).toIso8601String(),
          'gti': {'south': _gti(i % 24), 'east': _gti(i % 24) * 0.85, 'west': _gti(i % 24) * 0.85, 'flat': _gti(i % 24) * 0.95},
          'temp': 24.0 + 8 * _sun(i % 24),
          'aod': 0.4,
          'dust': 40.0,
          'precip': 0.0,
          'gust': 20.0,
        }
    ],
    'daily': [
      for (var d = 0; d < 4; d++)
        {
          'date': _ymd(d0.add(Duration(days: d))),
          'sunrise': d0.add(Duration(days: d, hours: 6, minutes: 20)).toIso8601String(),
          'sunset': d0.add(Duration(days: d, hours: 17, minutes: 30)).toIso8601String(),
        }
    ],
  };
}

double _sun(int h) => h < 7 || h > 17 ? 0 : 1 - ((h - 12).abs() / 6);
double _gti(int h) => 950 * _sun(h);
String _ymd(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
