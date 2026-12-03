import 'dart:math' as math;

/// Simple solar geometry (accurate to a few minutes — enough for planning).
class SunTimes {
  final double sunriseHour; // local decimal hour
  final double sunsetHour;
  const SunTimes(this.sunriseHour, this.sunsetHour);
  double get dayLength => sunsetHour - sunriseHour;
}

int dayOfYear(DateTime d) =>
    d.difference(DateTime(d.year, 1, 1)).inDays + 1;

/// Sunrise/sunset for latitude/longitude, local time at [utcOffsetHours]
/// (Sudan: +2).
SunTimes sunTimes(double lat, double lon, DateTime date,
    {double utcOffsetHours = 2}) {
  final n = dayOfYear(date);
  final g = 2 * math.pi / 365 * (n - 1);
  final decl = 0.006918 -
      0.399912 * math.cos(g) +
      0.070257 * math.sin(g) -
      0.006758 * math.cos(2 * g) +
      0.000907 * math.sin(2 * g) -
      0.002697 * math.cos(3 * g) +
      0.00148 * math.sin(3 * g);
  final eqTime = 229.18 *
      (0.000075 +
          0.001868 * math.cos(g) -
          0.032077 * math.sin(g) -
          0.014615 * math.cos(2 * g) -
          0.040849 * math.sin(2 * g));
  final latR = lat * math.pi / 180;
  final cosH = (math.cos(90.833 * math.pi / 180) /
          (math.cos(latR) * math.cos(decl))) -
      math.tan(latR) * math.tan(decl);
  final ha = math.acos(cosH.clamp(-1.0, 1.0)) * 180 / math.pi;
  final noonMin = 720 - 4 * lon - eqTime + utcOffsetHours * 60;
  return SunTimes((noonMin - 4 * ha) / 60, (noonMin + 4 * ha) / 60);
}

/// Split a daily irradiation [dailyWhPerM2] over the hours of the day with a
/// clear-sky (half-sine) shape between sunrise and sunset. Each entry is the
/// mean irradiance (W/m²) for that clock hour.
List<double> spreadDaily(double dailyWhPerM2, SunTimes sun) {
  final out = List<double>.filled(24, 0);
  final dl = sun.dayLength;
  if (dl <= 0) return out;
  // Integrate sin over each hour with 12 sub-steps.
  var total = 0.0;
  for (var h = 0; h < 24; h++) {
    var acc = 0.0;
    for (var s = 0; s < 12; s++) {
      final t = h + (s + 0.5) / 12;
      if (t > sun.sunriseHour && t < sun.sunsetHour) {
        acc += math.sin(math.pi * (t - sun.sunriseHour) / dl);
      }
    }
    out[h] = acc / 12;
    total += out[h];
  }
  if (total == 0) return out;
  final k = dailyWhPerM2 / total;
  for (var h = 0; h < 24; h++) {
    out[h] *= k;
  }
  return out;
}

/// Hourly air temperature from daily min/max (min at sunrise, max at 15:00).
List<double> hourlyTemperature(double tMin, double tMax, SunTimes sun) {
  final out = List<double>.filled(24, 0);
  final rise = sun.sunriseHour;
  const peak = 15.0;
  for (var h = 0; h < 24; h++) {
    final t = h + 0.5;
    double frac;
    if (t >= rise && t <= peak) {
      frac = (1 - math.cos(math.pi * (t - rise) / (peak - rise))) / 2;
    } else {
      // cooling from peak to next sunrise
      final span = 24 - peak + rise;
      final dt = t > peak ? t - peak : t + 24 - peak;
      frac = (1 + math.cos(math.pi * dt / span)) / 2;
    }
    out[h] = tMin + (tMax - tMin) * frac;
  }
  return out;
}
