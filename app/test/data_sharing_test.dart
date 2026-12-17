import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shams/app.dart';
import 'package:shams/services/services.dart';
import 'package:shams/state/app_state.dart';
import 'package:shams_engine/shams_engine.dart';

import 'helpers.dart';

/// Records every POST to /contribute; optionally slow (Render waking up).
class FakeContrib implements ContributionApi {
  final List<Map<String, Object?>> posted = [];
  final Duration delay;
  FakeContrib({this.delay = Duration.zero});
  @override
  Future<void> post(Map<String, Object?> payload) async {
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    posted.add(payload);
  }
}

SystemProfile thawra() => workedProfile().copyWith(
    areaId: 'thawra',
    battery: workedProfile().battery.copyWith(installDate: DateTime(2024, 6, 1)));

BatteryTestSession session(AppState s, {LoadSource src = LoadSource.inverter}) => BatteryTestSession(
    start: s.now(), labelWh: 4800, chemistry: Chemistry.gel, bankV: 24,
    readings: [LoadReading(s.now(), 400)], loadSource: src);

final result = evaluateBatteryTest(
    labelWh: 4800, chemistry: Chemistry.gel, deliveredWh: 2376, hours: 5.35, alarmed: true);
CutoffCheck cutoff(double? v) => cutoffCheck(switchOffV: v, bankV: 24, chemistry: Chemistry.gel);

Future<AppState> make(FakeContrib contrib, {Settings settings = const Settings(lang: 'en')}) async {
  final data = await testData();
  final store = storeWith(thawra())..data['settings'] = jsonEncode(settings.toJson());
  final base = fakeServices(store);
  final s = AppState(
      Services(
          store: base.store, api: base.api, speaker: base.speaker, sharer: base.sharer,
          scanner: base.scanner, compass: base.compass, notifier: base.notifier,
          clock: base.clock, contrib: contrib),
      data);
  await s.load();
  return s;
}

Future<void> runTest(AppState s, {double? v = 21.0, LoadSource src = LoadSource.inverter, bool settle = true}) async {
  await s.startBatteryTest(session(s, src: src));
  await s.saveBatteryTestResult(result, cutoff: cutoff(v));
  if (settle) await Future<void>.delayed(Duration.zero);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('sharing is off by default: no request is ever made to /contribute', () async {
    final c = FakeContrib();
    final s = await make(c);
    expect(s.settings.shareEnabled, isFalse);
    await runTest(s);
    await s.flushShareQueue();
    expect(c.posted, isEmpty);
    expect(s.shareQueue, isEmpty);
    expect(s.shouldAskToShare, isTrue); // asked once, after the first test
    s.dispose();
  });

  test('opted in: a valid test is posted with only allowlisted fields; neighbourhood → Omdurman', () async {
    final c = FakeContrib();
    final s = await make(c);
    expect(await s.setSharing(true), isTrue);
    expect(s.settings.installId, matches(RegExp(r'^[0-9a-f]{32}$')));
    await runTest(s);
    await s.flushShareQueue();
    expect(c.posted, hasLength(1));
    final p = c.posted.single;
    final allow = jsonDecode(File('../data/share_allowlist.json').readAsStringSync()) as Map;
    final allowed = {...(allow['required'] as Map).keys, ...(allow['optional'] as Map).keys};
    expect(p.keys.toSet().difference(allowed), isEmpty);
    expect([p['state'], p['city']], ['Khartoum', 'Omdurman']);
    expect(p['install_id'], s.settings.installId);
    expect(p['app_version'], kAppVersion);
    s.dispose();
  });

  test('early, cutoff not normal and label-watt tests are not sent', () async {
    final c = FakeContrib();
    final s = await make(c);
    await s.setSharing(true);
    await runTest(s, v: null); // cutoff not checked
    await runTest(s, v: 19.6); // cutoff low
    await runTest(s, src: LoadSource.labels);
    await s.update((p) => p.copyWith(importedAt: s.now())); // early
    await runTest(s);
    await s.flushShareQueue();
    expect(s.profile!.batteryTests.last.early, isTrue);
    expect(c.posted, isEmpty);
    s.dispose();
  });

  test('turning sharing off drops the ID and the queue; on again gives a new ID', () async {
    final s = await make(FakeContrib());
    await s.setSharing(true);
    final id1 = s.settings.installId;
    await s.setSharing(false);
    expect(s.settings.installId, isNull);
    await s.setSharing(true);
    expect(s.settings.installId, isNot(id1));
    s.dispose();
  });

  test('a phone that has ever activated installer mode cannot turn sharing on', () async {
    final c = FakeContrib();
    final s = await make(c, settings: const Settings(lang: 'en', installerEverActivated: true));
    expect(await s.setSharing(true), isFalse);
    expect(s.settings.shareEnabled, isFalse);
    await runTest(s);
    expect(s.shouldAskToShare, isFalse);
    expect(c.posted, isEmpty);
    // Even a tampered settings file cannot switch it on.
    final st = Settings.fromJson({...const Settings(installerEverActivated: true).toJson(), 'shareEnabled': true});
    expect(st.shareEnabled, isFalse);
    s.dispose();
  });

  testWidgets('API takes 60 s to wake: the contribution stays queued and no screen waits', (tester) async {
    final c = FakeContrib(delay: const Duration(seconds: 60));
    final s = (await tester.runAsync(() => make(c)))!;
    await s.setSharing(true);
    await tester.pumpWidget(ShamsApp(state: s));
    await tester.pumpAndSettle();
    final sw = Stopwatch()..start();
    await runTest(s, settle: false); // returns at once
    await tester.pump();
    expect(sw.elapsed, lessThan(const Duration(seconds: 5)));
    expect(s.shareQueue, hasLength(1));
    await tester.pump(const Duration(seconds: 30));
    expect(find.byType(MaterialApp), findsOneWidget); // UI keeps running
    expect(s.shareQueue, hasLength(1));
    expect(c.posted, isEmpty);
    await tester.pump(const Duration(seconds: 31));
    expect(c.posted, hasLength(1));
    expect(s.shareQueue, isEmpty);
    await tester.pumpWidget(const SizedBox());
    s.dispose();
  });

  test('pubspec version equals the version sent', () {
    final v = RegExp(r'^version: (\S+)\+', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync())![1];
    expect(v, kAppVersion);
  });
}
