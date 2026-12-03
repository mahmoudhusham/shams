// Renders real-font screenshots of key screens for visual review.
// Only runs with:  flutter test test/screenshots_test.dart --update-goldens
// (writes PNGs to test/shots/, which is git-ignored).
@Tags(['shots'])
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shams/screens/battery_test.dart';
import 'package:shams/screens/home.dart';
import 'package:shams/screens/improve.dart';
import 'package:shams/screens/quote_check.dart';
import 'package:shams/screens/settings.dart';
import 'package:shams/state/app_state.dart';

import 'helpers.dart';

Future<void> loadFont(String family, List<String> files) async {
  final l = FontLoader(family);
  for (final f in files) {
    if (File(f).existsSync()) {
      final b = File(f).readAsBytesSync();
      l.addFont(Future.value(ByteData.view(b.buffer)));
    }
  }
  await l.load();
}

void main() {
  final enabled = autoUpdateGoldenFiles;
  setUpAll(() async {
    if (!enabled) return;
    final flutterRoot = Platform.environment['FLUTTER_ROOT'] ?? '';
    final mf = '$flutterRoot/bin/cache/artifacts/material_fonts';
    // Segoe UI covers Latin + Arabic; stands in for Roboto + Noto Sans Arabic.
    await loadFont('Roboto', ['C:/Windows/Fonts/segoeui.ttf', 'C:/Windows/Fonts/segoeuib.ttf']);
    // Text with no family set uses the platform default (Roboto on Android).
    await loadFont('FlutterTest', ['C:/Windows/Fonts/segoeui.ttf', 'C:/Windows/Fonts/segoeuib.ttf']);
    await loadFont('MaterialIcons', ['$mf/materialicons-regular.otf']);
  });

  Future<void> shot(WidgetTester t, String name) async {
    await t.pumpAndSettle();
    await expectLater(find.byType(MaterialApp).first, matchesGoldenFile('shots/$name.png'));
  }

  Future<AppState> start(WidgetTester t, String lang, ThemeChoice theme, {bool onboarded = true, bool large = false}) async {
    final store = onboarded ? storeWith(workedProfile(), lang: lang) : englishStore();
    final s = await pumpApp(t, store: store);
    await s.updateSettings(s.settings.copyWith(lang: lang, theme: theme, largeText: large));
    await t.pumpAndSettle();
    return s;
  }

  Future<void> scroll(WidgetTester t, double dy) async {
    await t.drag(find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first, Offset(0, -dy));
    await t.pumpAndSettle();
  }

  for (final (lang, theme) in [('ar', ThemeChoice.dark), ('en', ThemeChoice.light)]) {
    final tag = '${lang}_${theme.name}';
    testWidgets('home $tag', (t) async {
      final s = await start(t, lang, theme);
      await shot(t, 'home_1_$tag');
      await scroll(t, 700);
      await shot(t, 'home_2_$tag');
      await scroll(t, 700);
      await shot(t, 'home_3_$tag');
      await scroll(t, 900);
      await shot(t, 'home_4_$tag');
      await disposeApp(t, s);
    }, skip: !enabled);

    testWidgets('quick start $tag', (t) async {
      final s = await start(t, lang, theme, onboarded: false);
      await shot(t, 'qs_1_$tag');
      await t.tap(find.byType(ListTile).at(1));
      await shot(t, 'qs_2_$tag');
      await t.tap(find.byType(FilledButton).last);
      await shot(t, 'qs_3_$tag');
      await t.tap(find.byType(FilledButton).last);
      await t.pumpAndSettle();
      await t.tap(find.byIcon(Icons.house_rounded));
      await shot(t, 'qs_4_$tag');
      await disposeApp(t, s);
    }, skip: !enabled);

    testWidgets('screens $tag', (t) async {
      final s = await start(t, lang, theme);
      final nav = t.state<NavigatorState>(find.byType(Navigator).first);
      for (final (name, w) in [
        ('battery', const BatteryDetailsScreen()),
        ('test', const BatteryTestScreen()),
        ('quote', const QuoteCheckScreen()),
        ('settings', const SettingsScreen()),
        ('improve', const ImproveScreen()),
      ]) {
        nav.push(MaterialPageRoute(builder: (_) => w));
        await shot(t, '${name}_$tag');
        nav.pop();
        await t.pumpAndSettle();
      }
      // "How was this calculated?" sheet from the lead sentence.
      await t.tap(find.byType(HomeScreen));
      await t.pumpAndSettle();
      final how = find.byIcon(Icons.calculate_outlined);
      await t.ensureVisible(how.first);
      await t.pumpAndSettle();
      await t.tap(how.first);
      await shot(t, 'how_$tag');
      await disposeApp(t, s);
    }, skip: !enabled);
  }

  testWidgets('home large text ar', (t) async {
    final s = await start(t, 'ar', ThemeChoice.dark, large: true);
    await shot(t, 'home_large_ar');
    await disposeApp(t, s);
  }, skip: !enabled);
}
