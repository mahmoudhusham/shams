import 'models.dart';
import 'solar.dart';

/// Minimal CSV parser (quoted fields supported, first row = header).
List<Map<String, String>> parseCsv(String text) {
  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var inQuotes = false;
  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (inQuotes) {
      if (c == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          field.write('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        field.write(c);
      }
    } else if (c == '"') {
      inQuotes = true;
    } else if (c == ',') {
      row.add(field.toString());
      field.clear();
    } else if (c == '\n' || c == '\r') {
      if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      row.add(field.toString());
      field.clear();
      if (row.any((f) => f.isNotEmpty)) rows.add(row);
      row = <String>[];
    } else {
      field.write(c);
    }
  }
  row.add(field.toString());
  if (row.any((f) => f.isNotEmpty)) rows.add(row);
  if (rows.isEmpty) return [];
  final header = rows.first.map((h) => h.trim().replaceAll('﻿', '')).toList();
  return [
    for (final r in rows.skip(1))
      {for (var i = 0; i < header.length; i++) header[i]: i < r.length ? r[i].trim() : ''}
  ];
}

class Area {
  final String id;
  final String stateAr, stateEn, nameAr, nameEn;
  final double lat, lon;
  const Area(this.id, this.stateAr, this.stateEn, this.nameAr, this.nameEn,
      this.lat, this.lon);

  static List<Area> fromCsv(String text) => [
        for (final r in parseCsv(text))
          Area(r['id']!, r['state_ar']!, r['state_en']!, r['name_ar']!,
              r['name_en']!, double.parse(r['lat']!), double.parse(r['lon']!))
      ];

  /// Search in Arabic or English names, ignoring case, hamza/taa marbuta
  /// variants and "al-" prefixes.
  bool matches(String q) {
    final n = normalizeSearch(q);
    if (n.isEmpty) return true;
    return [stateAr, stateEn, nameAr, nameEn]
        .any((s) => normalizeSearch(s).contains(n));
  }
}

String normalizeSearch(String s) => s
    .toLowerCase()
    .replaceAll(RegExp('[أإآ]'), 'ا')
    .replaceAll('ة', 'ه')
    .replaceAll('ى', 'ي')
    .replaceAll(RegExp(r'^(al|el)[- ]'), '')
    .replaceAll(RegExp(r'[\s\-_]'), '')
    .trim();

class MonthClimate {
  final int month;

  /// All-sky irradiation on a horizontal surface, kWh/m²/day (= sun-hours).
  final double ghiKWh;
  final double tMean;

  /// Extreme monthly min / max (NASA POWER T2M_MIN / T2M_MAX).
  final double tMin, tMax;

  /// Mean daily temperature range (T2M_RANGE). Null → (tMax − tMin) / 2.
  final double? tRange;
  const MonthClimate(this.month, this.ghiKWh, this.tMean, this.tMin, this.tMax,
      [this.tRange]);

  double get dailyRange => tRange ?? (tMax - tMin) / 2;
}

class Climatology {
  final String areaId;
  final double lat, lon;
  final List<MonthClimate> months;
  final String source;
  const Climatology(this.areaId, this.lat, this.lon, this.months,
      {this.source = 'NASA POWER'});

  MonthClimate month(int m) => months.firstWhere((e) => e.month == m);

  MonthClimate get worstMonth =>
      months.reduce((a, b) => a.ghiKWh <= b.ghiKWh ? a : b);

  /// Coldest expected morning (lowest monthly mean daily minimum).
  double get coldestMorningC =>
      months.map((m) => m.tMin).reduce((a, b) => a < b ? a : b);

  factory Climatology.fromJson(Map<String, dynamic> j) => Climatology(
        j['area'] as String,
        (j['lat'] as num).toDouble(),
        (j['lon'] as num).toDouble(),
        [
          for (final m in j['months'] as List)
            MonthClimate(
              (m['month'] as num).toInt(),
              (m['ghi_kwh_m2_day'] as num).toDouble(),
              (m['t2m_c'] as num).toDouble(),
              (m['t2m_min_c'] as num).toDouble(),
              (m['t2m_max_c'] as num).toDouble(),
              (m['t2m_range_c'] as num?)?.toDouble(),
            )
        ],
        source: j['source'] as String? ?? 'NASA POWER',
      );

  /// Synthesise 24 hourly weather values for [date] from the monthly
  /// averages (clear-sky shape, horizontal irradiance).
  List<HourWeather> hoursFor(DateTime date) {
    final m = month(date.month);
    final sun = sunTimes(lat, lon, date);
    final gti = spreadDaily(m.ghiKWh * 1000, sun);
    final t = hourlyTemperature(
        m.tMean - m.dailyRange / 2, m.tMean + m.dailyRange / 2, sun);
    final d0 = DateTime(date.year, date.month, date.day);
    return [
      for (var h = 0; h < 24; h++)
        HourWeather(time: d0.add(Duration(hours: h)), gti: gti[h], airC: t[h])
    ];
  }
}

class HourWeather {
  final DateTime time; // local time, start of the hour
  final double gti; // W/m² mean over the hour
  final double airC;
  final double? aod;
  final double? dust; // µg/m³
  final double? precipMm;
  final double? gustKmh;
  const HourWeather({
    required this.time,
    required this.gti,
    required this.airC,
    this.aod,
    this.dust,
    this.precipMm,
    this.gustKmh,
  });

  factory HourWeather.fromJson(Map<String, dynamic> j) => HourWeather(
        time: DateTime.parse(j['time'] as String),
        gti: (j['gti'] as num?)?.toDouble() ?? 0,
        airC: (j['temp'] as num?)?.toDouble() ?? 30,
        aod: (j['aod'] as num?)?.toDouble(),
        dust: (j['dust'] as num?)?.toDouble(),
        precipMm: (j['precip'] as num?)?.toDouble(),
        gustKmh: (j['gust'] as num?)?.toDouble(),
      );

  Map<String, dynamic> toJson() => {
        'time': time.toIso8601String(),
        'gti': gti,
        'temp': airC,
        'aod': aod,
        'dust': dust,
        'precip': precipMm,
        'gust': gustKmh,
      };
}

/// Forecast as served by the Shams backend (`/forecast?area=&facing=`).
class Forecast {
  final String areaId;
  final Facing facing;
  final DateTime fetchedAt;
  final List<HourWeather> hours;
  final Map<String, SunTimes> sun; // yyyy-mm-dd → times
  const Forecast(this.areaId, this.facing, this.fetchedAt, this.hours,
      {this.sun = const {}});

  factory Forecast.fromJson(Map<String, dynamic> j) {
    final sun = <String, SunTimes>{};
    for (final d in (j['daily'] as List? ?? [])) {
      final sr = DateTime.tryParse(d['sunrise'] as String? ?? '');
      final ss = DateTime.tryParse(d['sunset'] as String? ?? '');
      if (sr != null && ss != null) {
        sun[d['date'] as String] =
            SunTimes(sr.hour + sr.minute / 60, ss.hour + ss.minute / 60);
      }
    }
    return Forecast(
      j['area'] as String,
      Facing.values.firstWhere((f) => f.name == j['facing'],
          orElse: () => Facing.flat),
      DateTime.parse(j['fetched_at'] as String),
      [for (final h in j['hours'] as List) HourWeather.fromJson(Map<String, dynamic>.from(h))],
      sun: sun,
    );
  }

  /// 24 hours starting at local midnight of [date], or null if not covered.
  List<HourWeather>? dayHours(DateTime date) {
    final d0 = DateTime(date.year, date.month, date.day);
    final out = hours
        .where((h) =>
            !h.time.isBefore(d0) && h.time.isBefore(d0.add(const Duration(days: 1))))
        .toList();
    return out.length >= 24 ? out.sublist(0, 24) : null;
  }

  Duration age(DateTime now) => now.difference(fetchedAt);
}

/// Monthly normal aerosol optical depth per area (data/aod_normal.csv).
class AodNormals {
  final Map<String, List<double>> byArea;
  const AodNormals(this.byArea);
  static AodNormals fromCsv(String text) {
    final m = <String, List<double>>{};
    for (final r in parseCsv(text)) {
      m[r['area']!] = [for (var i = 1; i <= 12; i++) double.parse(r['m$i']!)];
    }
    return AodNormals(m);
  }

  double normal(String areaId, int month) =>
      byArea[areaId]?[month - 1] ?? 0.4;
}

/// A row of data/appliances.csv.
class Appliance {
  final String id, nameAr, nameEn, type, icon;
  final double watts, duty;
  const Appliance(this.id, this.nameAr, this.nameEn, this.watts, this.type,
      this.duty, this.icon);
  bool get isFridge => type == 'fridge';
  bool get isMotor => type == 'motor' || type == 'fridge';
  static List<Appliance> fromCsv(String text) => [
        for (final r in parseCsv(text))
          Appliance(r['id']!, r['name_ar']!, r['name_en']!,
              double.parse(r['default_w']!), r['type']!,
              double.parse(r['default_duty']!), r['icon'] ?? 'plug')
      ];
}

/// A row of data/chemistry.csv.
class ChemistryData {
  final String chemistry;
  final double maxWhPerKg, refWhPerKgLow, refWhPerKgHigh, dodMax, testTarget;
  final double cycleLife, cycleDod, calendarYears, tempHalvingC;

  /// DoD scaling table: depth (fraction) → cycle-life multiplier relative to
  /// the rated depth.
  final Map<double, double> dodScaling;
  const ChemistryData(
      this.chemistry,
      this.maxWhPerKg,
      this.refWhPerKgLow,
      this.refWhPerKgHigh,
      this.dodMax,
      this.testTarget,
      this.cycleLife,
      this.cycleDod,
      this.calendarYears,
      this.tempHalvingC,
      this.dodScaling);

  static Map<String, ChemistryData> fromCsv(String text) {
    final out = <String, ChemistryData>{};
    for (final r in parseCsv(text)) {
      final scaling = <double, double>{};
      for (final pair in r['dod_scaling']!.split(';')) {
        final kv = pair.split(':');
        if (kv.length == 2) {
          scaling[double.parse(kv[0])] = double.parse(kv[1]);
        }
      }
      out[r['chemistry']!] = ChemistryData(
        r['chemistry']!,
        double.parse(r['max_wh_per_kg']!),
        double.parse(r['ref_wh_per_kg_low']!),
        double.parse(r['ref_wh_per_kg_high']!),
        double.parse(r['dod_max']!),
        double.parse(r['test_target']!),
        double.parse(r['cycle_life']!),
        double.parse(r['cycle_dod']!),
        double.parse(r['calendar_years']!),
        double.parse(r['temp_halving_c']!),
        scaling,
      );
    }
    return out;
  }

  /// Cycle-life multiplier at actual depth [dod] (linear interpolation).
  double scalingAt(double dod) {
    if (dodScaling.isEmpty) return 1;
    final keys = dodScaling.keys.toList()..sort();
    if (dod <= keys.first) return dodScaling[keys.first]!;
    if (dod >= keys.last) return dodScaling[keys.last]!;
    for (var i = 0; i < keys.length - 1; i++) {
      final a = keys[i], b = keys[i + 1];
      if (dod >= a && dod <= b) {
        final t = (dod - a) / (b - a);
        return dodScaling[a]! + t * (dodScaling[b]! - dodScaling[a]!);
      }
    }
    return 1;
  }
}

/// Built-in chemistry defaults (mirrors data/chemistry.csv) so the engine
/// works without the asset in tests.
final Map<String, ChemistryData> kDefaultChemistry = {
  'flooded': ChemistryData('flooded', 45, 30, 40, 0.5, 0.7, 500, 0.5, 12, 8,
      {0.3: 1.8, 0.5: 1.0, 0.8: 0.55, 1.0: 0.4}),
  'gel': ChemistryData('gel', 45, 30, 40, 0.5, 0.7, 500, 0.5, 10, 8,
      {0.3: 1.8, 0.5: 1.0, 0.8: 0.55, 1.0: 0.4}),
  'agm': ChemistryData('agm', 45, 30, 40, 0.5, 0.7, 500, 0.5, 10, 8,
      {0.3: 1.8, 0.5: 1.0, 0.8: 0.55, 1.0: 0.4}),
  'lifepo4': ChemistryData('lifepo4', 170, 90, 160, 0.8, 0.8, 3500, 0.8, 15,
      15, {0.5: 1.6, 0.8: 1.0, 1.0: 0.8}),
  'unknown': ChemistryData('unknown', 45, 30, 40, 0.5, 0.7, 500, 0.5, 10, 8,
      {0.3: 1.8, 0.5: 1.0, 0.8: 0.55, 1.0: 0.4}),
};
