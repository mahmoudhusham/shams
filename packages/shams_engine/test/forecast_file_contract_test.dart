import 'dart:convert';
import 'dart:io';

import 'package:shams_engine/shams_engine.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

/// A real `forecast/omdurman.json` written by scripts/build_forecast.py
/// (Open-Meteo data, 10 Dec 2026). Guards the workflow↔app contract: if the
/// published shape drifts, this fails.
void main() {
  final j = jsonDecode(File('test/fixtures/forecast_file_omdurman.json').readAsStringSync())
      as Map<String, dynamic>;

  test('parses every facing from one area file', () {
    final south = Forecast.fromAreaFile(j, Facing.south);
    final east = Forecast.fromAreaFile(j, Facing.east);
    final flat = Forecast.fromAreaFile(j, Facing.unknown);
    expect(south.areaId, 'omdurman');
    expect(flat.facing, Facing.flat);
    expect(south.hours.length, 120); // yesterday + 4 days
    expect(south.fetchedAt.isUtc, isTrue);
    expect(south.hours.every((h) => h.gti >= 0), isTrue);
    expect(south.hours.where((h) => h.aod != null), isNotEmpty);
    expect(south.sun, isNotEmpty);
    final day = DateTime(2026, 12, 10);
    double morning(Forecast f) => f.hourAt(day.add(const Duration(hours: 8, minutes: 30)))!.gti;
    expect(morning(east), greaterThan(morning(south) * 0.9)); // east panels catch the morning sun
    expect(j['attribution'], 'Weather data by Open-Meteo.com (CC BY 4.0)');
  });

  test('hourAt finds the hour containing a moment', () {
    final f = Forecast.fromAreaFile(j, Facing.south);
    final h = f.hourAt(DateTime(2026, 12, 10, 12, 40))!;
    expect(h.time, DateTime(2026, 12, 10, 12));
    expect(f.hourAt(DateTime(2027, 1, 1)), isNull);
  });

  test('builds a forecast plan for the worked example', () {
    final f = Forecast.fromAreaFile(j, Facing.south);
    final now = DateTime(2026, 12, 10, 21, 30);
    final plan = buildPlan(PlanInputs(profile: workedProfile(), now: now, forecast: f));
    expect(plan.source, WeatherSource.forecast);
    expect(plan.night, isNotEmpty);
    expect(plan.tomorrow.expectedKWh, inInclusiveRange(5, 16));
  });
}
