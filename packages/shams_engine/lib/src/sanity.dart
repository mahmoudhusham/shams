/// Sanity ranges for every number the user can type. Out-of-range values ask
/// "did you mean …?" with a suggestion made by shifting the decimal point.
class SanityRange {
  final double min, max;
  const SanityRange(this.min, this.max);
  bool contains(double v) => v >= min && v <= max;
}

const Map<String, SanityRange> kSanity = {
  'panelW': SanityRange(50, 800),
  'panelCount': SanityRange(1, 60),
  'panelVoc': SanityRange(10, 100),
  'panelAge': SanityRange(0, 30),
  'panelsInSeries': SanityRange(1, 30),
  'tempCoeff': SanityRange(-0.8, 0.8), // %/°C (sign optional; always negative)
  'batteryAh': SanityRange(7, 400),
  'batteryV': SanityRange(2, 52),
  'batteryKWh': SanityRange(0.5, 30),
  'batteryCount': SanityRange(1, 32),
  'batteryWeight': SanityRange(2, 250),
  'labelWh': SanityRange(50, 30000),
  'inverterW': SanityRange(200, 20000),
  'inverterSurgeW': SanityRange(300, 60000),
  'inverterBatteryV': SanityRange(12, 48),
  'inverterMaxPvV': SanityRange(30, 1000),
  'inverterMaxPvW': SanityRange(100, 30000),
  'inverterChargeA': SanityRange(5, 300),
  'idleW': SanityRange(5, 200),
  'acChargeA': SanityRange(1, 150),
  'deviceW': SanityRange(1, 5000),
  'deviceHours': SanityRange(0, 24),
  'fridgeKWhYear': SanityRange(50, 1500),
  'loadW': SanityRange(20, 8000),
  'switchOffV': SanityRange(8, 70),
  'pvW': SanityRange(0, 30000),
  'dailyKWh': SanityRange(0, 150),
};

class SanityResult {
  final bool ok;
  final double? suggestion;
  const SanityResult(this.ok, [this.suggestion]);
}

/// Check [value] against [field]'s range; when outside, suggest the value
/// with the decimal point moved (÷10, ÷100, ÷1000, ×10, ×100, ×1000) that
/// lands inside the range, preferring the smallest shift.
SanityResult checkSanity(String field, double value) {
  final r = kSanity[field];
  if (r == null || r.contains(value)) return const SanityResult(true);
  for (final f in [10.0, 100.0, 1000.0]) {
    final down = value / f;
    if (r.contains(down)) return SanityResult(false, _tidy(down));
    final up = value * f;
    if (r.contains(up)) return SanityResult(false, _tidy(up));
  }
  return const SanityResult(false);
}

double _tidy(double v) => double.parse(v.toStringAsFixed(3));
