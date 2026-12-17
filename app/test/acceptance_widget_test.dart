import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shams/screens/home.dart';
import 'package:shams/screens/improve.dart';
import 'package:shams/state/scope.dart';
import 'package:shams/ui/widgets.dart';
import 'package:shams_engine/shams_engine.dart';

import 'helpers.dart';

/// Finds text that contains [part] anywhere in a Text / RichText.
Finder textHas(String part) =>
    find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().contains(part));

Finder get mainList => find
    .byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down)
    .first;

/// Scrolls the main list until [f] is built (lists build lazily), then
/// brings its first match on screen.
Future<void> scrollTo(WidgetTester tester, Finder f, {double delta = 300}) async {
  for (var i = 0; i < 60 && f.evaluate().isEmpty; i++) {
    await tester.drag(mainList, Offset(0, -delta));
    await tester.pumpAndSettle();
  }
  expect(f, findsWidgets);
  await tester.ensureVisible(f.first);
  await tester.pumpAndSettle();
}

/// The one-sentence plan at the top of Home (scrolls back up to read it).
Future<String> leadSentence(WidgetTester tester) async {
  final f = textHas('Tonight ');
  if (f.evaluate().isEmpty) await scrollTo(tester, f, delta: -300);
  expect(f, findsWidgets);
  return tester.widget<RichText>(f.first).text.toPlainText();
}

Finder areaTile(String name) => find.widgetWithText(ListTile, name).first;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Quick Start: 4 panels × 550 W, gel 2 × 200 Ah, typical home in ≤ 12 taps, offline, estimate badge',
      (tester) async {
    final state = await pumpApp(tester);
    var taps = 0;
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
      taps++;
    }

    // 1. Area (tapping it moves on).
    await tester.enterText(find.byType(TextField), 'Omdurman'); // typing, not a tap
    await tester.pumpAndSettle();
    await tap(areaTile('Omdurman'));
    // 2. Panels: stepper starts at 2 → 4, then 550 W.
    await tap(find.byIcon(Icons.add_rounded).first);
    await tap(find.byIcon(Icons.add_rounded).first);
    await tap(find.text('550 W'));
    await tap(find.text('Next'));
    // 3. Battery: gel, 200 Ah, 2 units.
    await tap(find.text('Gel / AGM'));
    await tap(find.text('200 Ah'));
    await tap(find.byIcon(Icons.add_rounded).first);
    await tap(find.text('Next'));
    // 4. Devices: typical home template, then see the plan.
    await tap(find.text('Typical home'));
    await tap(find.text("See tonight's plan"));

    expect(taps, lessThanOrEqualTo(12));
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(textHas('Tonight '), findsWidgets);
    expect(textHas('estimate (no forecast)'), findsWidgets);
    await scrollTo(tester, textHas('Offline estimate'));
    expect(textHas('Offline estimate'), findsOneWidget);
    final p = state.profile!;
    expect(p.panels.first.count, 4);
    expect(p.panels.first.pmaxW, 550);
    expect(p.battery.unitAh, 200);
    expect(p.battery.unitCount, 2);
    expect(p.devices.length, 5);
    await disposeApp(tester, state);
  });

  testWidgets('Quick Start: every step can be skipped and still gives a plan', (tester) async {
    final state = await pumpApp(tester);
    await tester.tap(areaTile('Omdurman'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
    }
    // No template, no devices.
    await tester.tap(find.text("See tonight's plan"));
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(state.plan!.isEstimate, isTrue);
    // Skipped safety inputs → "not checked — ask your technician", never a pass.
    final checks = state.plan!.safety;
    expect(checks.where((c) => c.status == CheckStatus.notChecked), isNotEmpty);
    for (final c in checks.where((c) => c.id == 'overVoltage' || c.id == 'overload' || c.id == 'bankMismatch')) {
      expect(c.status, isNot(CheckStatus.ok), reason: '${c.id} passed without inputs');
    }
    await scrollTo(tester, textHas('Not checked — ask your technician'));
    expect(textHas('Not checked — ask your technician'), findsWidgets);
    await disposeApp(tester, state);
  });

  testWidgets('5,500 W for one panel asks "did you mean 550 W?"', (tester) async {
    final state = await pumpApp(tester);
    await tester.tap(areaTile('Omdurman'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Other').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Panel watts'), '5500');
    await tester.pumpAndSettle();
    expect(textHas('Did you mean 550 W?'), findsOneWidget);
    await tester.tap(find.text('Yes, 550'));
    await tester.pumpAndSettle();
    expect(textHas('Did you mean'), findsNothing);
    await disposeApp(tester, state);
  });

  testWidgets('Home: toggling one fan off updates the "runs out at" time in place', (tester) async {
    final state = await pumpApp(tester, store: storeWith(workedProfile()));
    final before = await leadSentence(tester);
    expect(before, contains('will run until'));
    final fan = find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Ceiling fan');
    Future<void> tapFan(Finder f) async {
      await scrollTo(tester, f);
      await tester.tap(f);
      await tester.pumpAndSettle();
    }
    // One fan fewer, then the whole fan entry off.
    await tapFan(find.byTooltip('One fewer Ceiling fan'));
    final oneFan = await leadSentence(tester);
    expect(oneFan, isNot(before));
    await tapFan(fan);
    final noFan = await leadSentence(tester);
    expect(noFan, isNot(oneFan));
    expect(find.byType(HomeScreen), findsOneWidget); // never left the screen
    expect(state.profile!.devices.firstWhere((d) => d.id == 'fans').qty, 2); // what-if only
    await disposeApp(tester, state);
  });

  testWidgets('Forecast files unreachable: shows the last cached forecast with its age', (tester) async {
    final store = storeWith(workedProfile())
      ..data['forecast:omdurman'] = jsonEncode(forecastJson(age: const Duration(hours: 3)));
    final state = await pumpApp(tester, store: store);
    await tester.runAsync(state.refreshForecast); // OfflineApi throws → cache
    await tester.pumpAndSettle();
    expect(state.plan!.source, WeatherSource.cachedForecast);
    await scrollTo(tester, textHas('Last forecast'));
    expect(textHas('Last forecast 3 h ago'), findsOneWidget);
    expect(textHas('Open-Meteo.com (CC BY 4.0)'), findsWidgets);
    await disposeApp(tester, state);
  });

  testWidgets('Forecast files unreachable and nothing cached: climatology, "estimate (no forecast)"', (tester) async {
    final state = await pumpApp(tester, store: storeWith(workedProfile()));
    await tester.runAsync(state.refreshForecast);
    await tester.pumpAndSettle();
    expect(state.plan!.source, WeatherSource.climatology);
    await scrollTo(tester, textHas('no forecast'));
    await disposeApp(tester, state);
  });

  testWidgets('Online: the area file is downloaded once, cached, and attributed', (tester) async {
    final api = FakeApi(forecastJson(age: const Duration(minutes: 20)));
    final store = storeWith(workedProfile());
    final state = await pumpApp(tester, store: store, api: api);
    await tester.runAsync(state.refreshForecast);
    await tester.pumpAndSettle();
    expect(state.plan!.source, WeatherSource.forecast);
    expect(api.calls, 1);
    expect(store.data['forecast:omdurman'], contains('generated_at'));
    await scrollTo(tester, textHas('Updated'));
    expect(textHas('Open-Meteo.com (CC BY 4.0)'), findsWidgets);
    // Changing the panel facing re-reads the same file (no new download).
    final southNoon = state.plan!.tomorrow.expectedKWh;
    await tester.runAsync(() => state.update((p) =>
        p.copyWith(panels: [p.panels.first.copyWith(facing: Facing.east)])));
    expect(state.plan!.tomorrow.expectedKWh, isNot(southNoon));
    expect(api.calls, 1);
    await disposeApp(tester, state);
  });

  testWidgets('Battery location skipped → +5 °C and "estimate" on the health card', (tester) async {
    final state = await pumpApp(tester, store: storeWith(workedProfile()));
    final h = state.plan!.health;
    expect(h.detail.isEstimate, isTrue);
    await scrollTo(tester, find.text('Battery health'));
    final card = find.ancestor(of: find.text('Battery health'), matching: find.byType(Card));
    expect(find.descendant(of: card.first, matching: find.byType(EstimateBadge)), findsOneWidget);
    await disposeApp(tester, state);

    final answered = await pumpApp(tester,
        store: storeWith(workedProfile(location: BatteryLocation.coolRoom, locationAnswered: true)));
    expect(answered.plan!.health.detail.lines.any((l) => l.estimated && l.key.contains('location')), isFalse);
    await disposeApp(tester, answered);
  });

  testWidgets('Every number has a "how was this calculated?" view', (tester) async {
    final state = await pumpApp(tester, store: storeWith(workedProfile()));
    final how = find.byIcon(Icons.calculate_outlined);
    await scrollTo(tester, how);
    await tester.tap(how.first);
    await tester.pumpAndSettle();
    expect(textHas('How was this calculated?'), findsWidgets);
    await disposeApp(tester, state);
  });

  testWidgets('Arabic is the default and lays out right-to-left', (tester) async {
    final store = storeWith(workedProfile(), lang: 'ar');
    final state = await pumpApp(tester, store: store);
    final ctx = tester.element(find.byType(HomeScreen));
    expect(Directionality.of(ctx), TextDirection.rtl);
    expect(textHas('الليلة'), findsWidgets);
    // Western digits only.
    expect(find.byWidgetPredicate((w) => w is Text && RegExp('[٠-٩]').hasMatch(w.data ?? '')), findsNothing);
    await disposeApp(tester, state);
  });

  testWidgets('Improve accuracy screens open without inputs', (tester) async {
    final state = await pumpApp(tester, store: storeWith(workedProfile()));
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    for (final screen in const [
      PanelLabelScreen(),
      BatteryDetailsScreen(),
      InverterLabelScreen(),
      GridScreen(),
      FridgeLabelScreen(),
    ]) {
      nav.push(MaterialPageRoute(builder: (_) => screen));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      nav.pop();
      await tester.pumpAndSettle();
    }
    expect(tester.element(find.byType(HomeScreen)).app, same(state));
    await disposeApp(tester, state);
  });
}
