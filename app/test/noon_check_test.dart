import 'package:flutter_test/flutter_test.dart';
import 'package:shams/state/app_state.dart';

import 'helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<AppState> at(DateTime now, {Duration age = const Duration(hours: 1)}) async {
    final data = await testData();
    final s = AppState(
        fakeServices(storeWith(workedProfile()), api: FakeApi(forecastJson(age: age)), now: now), data);
    await s.load();
    await s.refreshForecast();
    return s;
  }

  test('noon check uses the current hour of the latest forecast file, with its age', () async {
    // File generated at 11:30, checked at 12:30.
    final s = await at(DateTime(2026, 12, 3, 12, 30), age: kTestNow.difference(DateTime(2026, 12, 3, 11, 30)));
    final cur = s.currentForecastHour()!;
    expect(cur.hour.time, DateTime(2026, 12, 3, 12));
    expect(cur.hour.gti, 950); // south column at solar noon
    expect(cur.age, const Duration(hours: 1));
    s.dispose();
  });

  test('no forecast at all → null (the screen says it needs internet)', () async {
    final data = await testData();
    final s = AppState(fakeServices(storeWith(workedProfile())), data);
    await s.load();
    await s.refreshForecast();
    expect(s.currentForecastHour(), isNull);
    s.dispose();
  });
}
