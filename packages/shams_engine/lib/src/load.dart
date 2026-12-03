import 'models.dart';

/// Fraction of hour [h] (0–23) during which a device scheduled in [block] for
/// [hours] hours is running.
double coverage(TimeBlock block, double hours, int h) {
  final hrs = hours.clamp(0, 24).toDouble();
  if (block == TimeBlock.allDay) return hrs / 24;
  final a = block.anchorHour;
  final k = (h - a) % 24;
  return (hrs - k).clamp(0.0, 1.0);
}

/// Average AC load (W) in each hour of the day for the given devices, not
/// including inverter idle draw.
List<double> hourlyDeviceLoadW(List<Device> devices, int month) {
  final out = List<double>.filled(24, 0);
  for (final d in devices) {
    final q = d.activeQty;
    if (q == 0 || d.hours <= 0) continue;
    final w = d.avgWPerUnit(month) * q;
    for (var h = 0; h < 24; h++) {
      out[h] += w * coverage(d.block, d.hours, h);
    }
  }
  return out;
}

/// Whether the device runs at any point in hour [h].
bool runsInHour(Device d, int h) =>
    d.activeQty > 0 && coverage(d.block, d.hours, h) > 0;

/// Hours [from, to) wrapping midnight, e.g. 18 → 6.
Iterable<int> hourRange(int from, int to) sync* {
  var h = from % 24;
  final end = to % 24;
  do {
    yield h;
    h = (h + 1) % 24;
  } while (h != end);
}

/// Device Wh per day (all devices, no idle).
double deviceDailyWh(List<Device> devices, int month) =>
    devices.fold(0.0, (s, d) => s + d.dailyWh(month));

/// Device Wh during the night window [from, to) (default 18:00–06:00).
double deviceNightWh(List<Device> devices, int month,
    {int from = 18, int to = 6}) {
  final hourly = hourlyDeviceLoadW(devices, month);
  return hourRange(from, to).fold(0.0, (s, h) => s + hourly[h]);
}

/// Hours in a wrapped window.
int windowLength(int from, int to) => ((to - from) % 24 == 0) ? 24 : (to - from) % 24;
