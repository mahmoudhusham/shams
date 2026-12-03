import 'dart:convert';
import 'dart:io';

import 'package:shams_engine/shams_engine.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

/// A real `/forecast` response from the backend (Open-Meteo data,
/// Omdurman, south-facing, fetched 3 Dec 2026). Guards the app↔server
/// contract: if the backend shape drifts, this fails.
void main() {
  final j = jsonDecode(File('test/fixtures/backend_forecast_omdurman_south.json').readAsStringSync())
      as Map<String, dynamic>;
  final f = Forecast.fromJson(j);

  test('parses the backend payload', () {
    expect(f.areaId, 'omdurman');
    expect(f.facing, Facing.south);
    expect(f.hours.length, 120); // yesterday + 4 days
    expect(f.fetchedAt.isUtc, isTrue);
    expect(f.hours.every((h) => h.gti >= 0), isTrue);
    expect(f.hours.where((h) => h.aod != null), isNotEmpty);
    expect(f.sun, isNotEmpty);
    final noon = f.hours.firstWhere((h) => h.time.hour == 12);
    expect(noon.gti, greaterThan(500));
    expect(j['attribution'], 'Weather data by Open-Meteo.com (CC BY 4.0)');
  });

  test('builds a forecast plan for the worked example', () {
    final now = DateTime(2026, 12, 3, 21, 30);
    final plan = buildPlan(PlanInputs(profile: workedProfile(), now: now, forecast: f));
    expect(plan.source, WeatherSource.forecast);
    expect(plan.night, isNotEmpty);
    // December in Omdurman: 2.2 kWp gives roughly 9–14 kWh on a clear day.
    expect(plan.tomorrow.expectedKWh, inInclusiveRange(7, 16));
  });
}
