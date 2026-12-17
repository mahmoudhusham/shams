import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shams/screens/battery_test.dart';
import 'package:shams/services/services.dart';
import 'package:shams/state/app_state.dart';
import 'package:shams_engine/shams_engine.dart';

import 'helpers.dart';

Finder textHas(String part) =>
    find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().contains(part));

BatteryTestSession session(AppState s, {LoadSource src = LoadSource.inverter}) => BatteryTestSession(
      start: s.now(),
      labelWh: 4800,
      chemistry: Chemistry.gel,
      bankV: 24,
      readings: [LoadReading(s.now(), 400)],
      loadSource: src,
      remindAt: s.now().add(const Duration(hours: 8)),
    );

BatteryTestResult alarmAt535() => evaluateBatteryTest(
    labelWh: 4800, chemistry: Chemistry.gel, deliveredWh: 2376, hours: 5.35, alarmed: true);

Future<void> openTest(WidgetTester tester) async {
  tester.state<NavigatorState>(find.byType(Navigator).first)
      .push(MaterialPageRoute(builder: (_) => const BatteryTestScreen()));
  await tester.pumpAndSettle();
}

Future<void> see(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(f, 200,
      scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).last);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('load reminders are every 30 minutes, silent', (tester) async {
    final state = await pumpApp(tester, store: storeWith(workedProfile()));
    await tester.runAsync(() => state.startBatteryTest(session(state)));
    final log = (state.services.notifier as NoopNotifier).log.where((l) => l.startsWith('schedule:91'));
    final times = [for (final l in log) DateTime.parse(l.split(':').sublist(2, 5).join(':'))];
    expect(times.first, kTestNow.add(const Duration(minutes: 30)));
    expect(times[1].difference(times[0]), const Duration(minutes: 30));
    expect(times.length, 16); // 8 h reminder → 16 half-hours
    await disposeApp(tester, state);
  });

  testWidgets('installer-QR system tested too soon: "early result", health unchanged', (tester) async {
    final p = workedProfile().copyWith(
        battery: workedProfile().battery.copyWith(installDate: DateTime(2024, 12, 1)),
        importedAt: kTestNow.subtract(const Duration(days: 4)));
    final state = await pumpApp(tester, store: storeWith(p));
    final healthBefore = state.plan!.health.health;
    await tester.runAsync(() => state.startBatteryTest(session(state)));
    await openTest(tester);
    await tester.tap(find.text('Low-battery alarm / inverter switched off now'));
    await tester.pumpAndSettle();
    expect(textHas('Early result: test again from 13/12/2026'), findsOneWidget);
    await tester.runAsync(() => state.saveBatteryTestResult(alarmAt535()));
    final rec = state.profile!.batteryTests.single;
    expect(rec.early, isTrue);
    expect(rec.validFrom, DateTime(2026, 12, 13));
    expect(state.plan!.health.health, closeTo(healthBefore, 1e-9));
    await disposeApp(tester, state);
  });

  testWidgets('family system installed two years ago: a test counts at once', (tester) async {
    final p = workedProfile().copyWith(
        battery: workedProfile().battery.copyWith(installDate: DateTime(2024, 12, 1)));
    final state = await pumpApp(tester, store: storeWith(p));
    await tester.runAsync(() => state.startBatteryTest(session(state)));
    await tester.runAsync(() => state.saveBatteryTestResult(alarmAt535()));
    expect(state.profile!.batteryTests.single.early, isFalse);
    expect(state.plan!.health.health, closeTo(0.55, 0.01));
    await disposeApp(tester, state);
  });

  testWidgets('switch-off voltage 19.6 V on a 24 V lead-acid bank → cutoff low + technician', (tester) async {
    final p = workedProfile().copyWith(
        battery: workedProfile().battery.copyWith(installDate: DateTime(2024, 12, 1)));
    final state = await pumpApp(tester, store: storeWith(p));
    await tester.runAsync(() => state.startBatteryTest(session(state, src: LoadSource.labels)));
    await openTest(tester);
    await tester.tap(find.text('Low-battery alarm / inverter switched off now'));
    await tester.pumpAndSettle();
    await see(tester, find.text('Cutoff not checked.'));
    final field = find.widgetWithText(TextField, 'Switch-off voltage');
    await see(tester, field);
    await tester.enterText(field, '19.6');
    await tester.pumpAndSettle();
    expect(find.textContaining('Cutoff set unusually low'), findsOneWidget);
    expect(find.textContaining('Ask a qualified technician'), findsOneWidget);
    await tester.enterText(field, '21');
    await tester.pumpAndSettle();
    expect(find.text('Cutoff voltage is normal.'), findsOneWidget);
    final save = find.text('Save the result');
    await see(tester, save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    final rec = state.profile!.batteryTests.single;
    expect([rec.cutoff, rec.switchOffV, rec.loadSource], ['normal', 21.0, 'labels']);
    await disposeApp(tester, state);
  });
}
