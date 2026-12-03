import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shams/l10n/strings_ar.dart';
import 'package:shams/l10n/strings_en.dart';
import 'package:shams/state/app_state.dart';
import 'package:shams/screens/battery_test.dart' show LoadSource;
import 'package:shams_engine/shams_engine.dart';

Iterable<String> dartFiles(String dir) => Directory(dir)
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => f.path.endsWith('.dart'))
    .map((f) => f.readAsStringSync());

void main() {
  test('Arabic and English have exactly the same keys', () {
    expect(kAr.keys.toSet().difference(kEn.keys.toSet()), isEmpty, reason: 'only in Arabic');
    expect(kEn.keys.toSet().difference(kAr.keys.toSet()), isEmpty, reason: 'only in English');
  });

  test('placeholders match between languages', () {
    final ph = RegExp(r'\{(\w+)\}');
    for (final k in kEn.keys) {
      final en = ph.allMatches(kEn[k]!).map((m) => m[1]).toSet();
      final ar = ph.allMatches(kAr[k]!).map((m) => m[1]).toSet();
      expect(ar, en, reason: k);
    }
  });

  test('every literal key used in the app exists', () {
    final use = RegExp(r"""\bs\.t\('([^'$]+)'""");
    final missing = <String>{};
    for (final src in dartFiles('lib')) {
      for (final m in use.allMatches(src)) {
        if (!kEn.containsKey(m[1])) missing.add(m[1]!);
      }
    }
    expect(missing, isEmpty);
  });

  test('every dynamic key family is complete', () {
    final keys = <String>[
      for (final v in Chemistry.values) ...['chem.${v.name}', 'chem.${v.name}.hint'],
      for (final v in Facing.values) 'facing.${v.name}',
      for (final v in Shade.values) 'shade.${v.name}',
      for (final v in BatteryLocation.values) 'loc.${v.name}',
      for (final v in BatteryConnection.values) 'conn.${v.name}',
      for (final v in TimeBlock.values) 'block.${v.name}',
      for (final v in GridAvailability.values) 'grid.${v.name}',
      for (final v in CheckStatus.values) 'status.${v.name}',
      for (final v in ThemeChoice.values) 'set.theme.${v.name}',
      for (final v in QuoteVerdict.values) 'quote.v.${v.name}',
      for (final v in PanelCheckVerdict.values) 'check.v.${v.name}',
      for (final v in LoadSource.values) 'test.src.${v.name}',
      for (final i in ['panels', 'battery', 'inverter']) 'quote.item.$i',
      for (final id in ['bankMismatch', 'chargeCurrent', 'overVoltage', 'overload', 'surge']) ...[
        'safety.$id',
        'safety.$id.ok',
      ],
      for (var m = 1; m <= 12; m++) 'month.$m',
      for (final k in EngineConstants.editableRanges.keys) 'x.$k',
    ];
    expect(keys.where((k) => !kEn.containsKey(k)).toList(), isEmpty);
  });

  test('every "how was this calculated?" line and formula has a label', () {
    final line = RegExp(r"""ExplainLine\.(?:input|assume|constant|step|result)\(\s*'([^'$:]+)'""");
    final formula = RegExp(r"""Explained(?:<[^>]*>)?\([^,]+,\s*'([a-zA-Z0-9_.]+)'""");
    final missing = <String>{};
    for (final src in dartFiles('../packages/shams_engine/lib')) {
      for (final m in line.allMatches(src)) {
        if (!kEn.containsKey('x.${m[1]}')) missing.add('x.${m[1]}');
      }
      for (final m in formula.allMatches(src)) {
        if (!kEn.containsKey('f.${m[1]}')) missing.add('f.${m[1]}');
      }
    }
    expect(missing, isEmpty);
  });

  test('wording rules: no "fake"/"scam", attribution present, safety ends with technician', () {
    final banned = RegExp(r'\b(fake|scam|fraud)', caseSensitive: false);
    final bannedAr = RegExp('مزيف|مزيفة|نصب|احتيال|مضروب|مغشوش');
    for (final e in kEn.entries) {
      expect(banned.hasMatch(e.value), isFalse, reason: e.key);
    }
    for (final e in kAr.entries) {
      expect(bannedAr.hasMatch(e.value), isFalse, reason: e.key);
    }
    expect(kEn['attribution'], contains('Weather data by Open-Meteo.com (CC BY 4.0)'));
    expect(kAr['attribution'], contains('Open-Meteo.com (CC BY 4.0)'));
    expect(kEn['askTech'], 'Ask a qualified technician.');
    expect(kEn.values.any((v) => v.contains('stores much less than its label says')), isTrue);
  });

  test('Western digits only in Arabic strings', () {
    final easternDigits = RegExp('[٠-٩]');
    for (final e in kAr.entries) {
      expect(easternDigits.hasMatch(e.value), isFalse, reason: e.key);
    }
  });
}
