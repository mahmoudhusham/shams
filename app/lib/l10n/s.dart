import 'package:flutter/widgets.dart';
import 'package:shams_engine/shams_engine.dart';

import '../state/scope.dart';
import 'strings_ar.dart';
import 'strings_en.dart';

/// Translations. Arabic is the primary language; numbers always use Western
/// digits (0–9).
class S {
  final String lang;
  const S(this.lang);

  static S of(BuildContext context) => S(AppScope.of(context).settings.lang);

  bool get ar => lang == 'ar';
  Map<String, String> get _m => ar ? kAr : kEn;

  /// Translate [key]; `{name}` placeholders are filled from [args].
  String t(String key, [Map<String, Object?> args = const {}]) {
    var s = _m[key] ?? kEn[key] ?? key;
    args.forEach((k, v) => s = s.replaceAll('{$k}', '$v'));
    return s;
  }

  bool has(String key) => _m.containsKey(key);

  /// Western-digit number with thousands separators.
  String n(num v, [int decimals = 0]) {
    if (v.isNaN || v.isInfinite) return '—';
    final neg = v < 0;
    final fixed = v.abs().toStringAsFixed(decimals);
    final parts = fixed.split('.');
    final b = StringBuffer();
    final i = parts[0];
    for (var k = 0; k < i.length; k++) {
      if (k > 0 && (i.length - k) % 3 == 0) b.write(',');
      b.write(i[k]);
    }
    final out = parts.length > 1 ? '$b.${parts[1]}' : b.toString();
    return neg ? '-$out' : out;
  }

  /// Smart decimals: 1 decimal below 10, else none.
  String nn(num v) => n(v, v.abs() < 10 && v != v.roundToDouble() ? 1 : 0);

  String pct(double fraction) => '${n(fraction * 100)}%';

  /// "3:40 am" / "3:40 صباحاً"
  String time(DateTime t) {
    final h12 = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final mm = t.minute.toString().padLeft(2, '0');
    final am = t.hour < 12;
    return ar
        ? '$h12:$mm ${am ? 'صباحاً' : 'مساءً'}'
        : '$h12:$mm ${am ? 'am' : 'pm'}';
  }

  /// "8 h 48 min" / "8 ساعات و48 دقيقة"
  /// Arabic counted noun: 1 ساعة, 2 → ساعتين, 3–10 plural, 11+ singular.
  static String _arCount(int n, String one, String two, String few) => n == 1
      ? one
      : n == 2
          ? two
          : n <= 10
              ? '$n $few'
              : '$n $one';

  /// "8 months" / "8 شهور".
  String months(double m) {
    final n = m.isFinite ? m.round().clamp(1, 9999) : 0;
    if (ar) return _arCount(n, 'شهر', 'شهرين', 'شهور');
    return n == 1 ? '1 month' : '${this.n(n)} months';
  }

  String duration(double hours) {
    if (hours.isInfinite || hours.isNaN) return '—';
    final total = (hours * 60).round();
    final h = total ~/ 60, m = total % 60;
    if (ar) {
      final hs = h == 0 ? '' : _arCount(h, 'ساعة', 'ساعتين', 'ساعات');
      final ms = m == 0 ? '' : _arCount(m, 'دقيقة', 'دقيقتين', 'دقايق');
      if (hs.isEmpty) return ms.isEmpty ? '0 دقيقة' : ms;
      return ms.isEmpty ? hs : '$hs و$ms';
    }
    if (h == 0) return '$m min';
    return m == 0 ? '$h h' : '$h h $m min';
  }

  String date(DateTime d) => '${d.day}/${d.month}/${d.year}';

  String ago(Duration d) {
    if (d.inMinutes < 60) return t('ago.min', {'n': d.inMinutes});
    if (d.inHours < 48) return t('ago.h', {'n': d.inHours});
    return t('ago.d', {'n': d.inDays});
  }

  String areaName(Area a) => ar ? a.nameAr : a.nameEn;
  String stateName(Area a) => ar ? a.stateAr : a.stateEn;

  String appliance(Appliance? a, Device d) {
    if (d.customName != null && d.customName!.isNotEmpty) return d.customName!;
    if (a == null) return t('device.custom');
    return ar ? a.nameAr : a.nameEn;
  }

  /// "How was this calculated?" line label.
  String explainLabel(String key) {
    if (key.startsWith('device:')) return t('x.device');
    return t('x.$key');
  }

  String enumLabel(Enum e) => t('${e.runtimeType.toString().toLowerCase()}.${e.name}');
}
