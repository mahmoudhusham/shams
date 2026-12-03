/// Parses text recognised from a panel / battery / inverter label (on-device
/// OCR) into candidate values. Every value is shown to the user for
/// confirmation and never saved automatically.
class ParsedLabel {
  final Map<String, double> values;
  const ParsedLabel(this.values);
  double? operator [](String k) => values[k];
  bool get isEmpty => values.isEmpty;
}

final _num = r'(\d+(?:[.,]\d+)?)';

double _p(String s) => double.parse(s.replaceAll(',', '.'));

String _normalise(String text) {
  // Arabic-Indic digits → Western; unify separators and spaces.
  const ar = '٠١٢٣٤٥٦٧٨٩';
  const fa = '۰۱۲۳۴۵۶۷۸۹';
  final b = StringBuffer();
  for (final ch in text.split('')) {
    final i = ar.indexOf(ch);
    final j = fa.indexOf(ch);
    b.write(i >= 0 ? '$i' : j >= 0 ? '$j' : ch);
  }
  return b
      .toString()
      .replaceAll('٫', '.')
      .replaceAll(RegExp(r'[ \t]+'), ' ')
      .replaceAll('：', ':');
}

ParsedLabel parseLabel(String raw) {
  final t = _normalise(raw);
  final out = <String, double>{};

  void first(String key, List<RegExp> res, {double scale = 1}) {
    if (out.containsKey(key)) return;
    for (final re in res) {
      final m = re.firstMatch(t);
      if (m != null) {
        out[key] = _p(m.group(1)!) * scale;
        return;
      }
    }
  }

  RegExp r(String s) => RegExp(s, caseSensitive: false, multiLine: true);

  // Panel
  first('pmaxW', [
    r('(?:P\\s*max|Pmpp|Pm|Maximum\\s+Power|Rated\\s+(?:Maximum\\s+)?Power)[^\\d\\n]{0,25}$_num\\s*W'),
    r('$_num\\s*Wp\\b'),
  ]);
  first('vocV', [r('(?:V\\s*oc|Open[- ]Circuit\\s+Voltage)[^\\d\\n]{0,25}$_num\\s*V')]);
  first('iscA', [r('(?:I\\s*sc|Short[- ]Circuit\\s+Current)[^\\d\\n]{0,25}$_num\\s*A')]);
  first('vmpV', [r('(?:V\\s*mp|Vmpp|Maximum\\s+Power\\s+Voltage)[^\\d\\n]{0,25}$_num\\s*V')]);
  // Temperature coefficients (%/°C), sign forced negative.
  final tcP = r('(?:Temperature\\s+Coefficient\\s+of\\s+P\\s*max|γ|TC\\s*\\(?P\\s*max\\)?|P\\s*max\\s+temp[^\\n]*?)[^\\d\\n-]{0,25}(-?\\s*\\d+(?:[.,]\\d+)?)\\s*%')
      .firstMatch(t);
  if (tcP != null) {
    out['pmaxTempCoeffPct'] = -_p(tcP.group(1)!.replaceAll(RegExp(r'[\s-]'), '')).abs();
  }
  final tcV = r('(?:Temperature\\s+Coefficient\\s+of\\s+V\\s*oc|β|TC\\s*\\(?V\\s*oc\\)?)[^\\d\\n-]{0,25}(-?\\s*\\d+(?:[.,]\\d+)?)\\s*%')
      .firstMatch(t);
  if (tcV != null) {
    out['vocTempCoeffPct'] = -_p(tcV.group(1)!.replaceAll(RegExp(r'[\s-]'), '')).abs();
  }

  // Battery
  first('ah', [r('$_num\\s*Ah\\b')]);
  first('kwh', [r('$_num\\s*kWh\\b')]);
  if (!out.containsKey('kwh')) {
    first('wh', [r('$_num\\s*Wh\\b')]);
  }
  // Nominal voltage: "12V" near Ah, or "Nominal Voltage 12.8V".
  first('batteryV', [
    r('(?:Nominal\\s+Voltage|Rated\\s+Voltage|Battery\\s+Voltage)[^\\d\\n]{0,20}$_num\\s*V(?:DC)?\\b'),
    r('\\b$_num\\s*V\\s*[/ ,-]?\\s*\\d+(?:[.,]\\d+)?\\s*Ah'),
  ]);

  // Inverter
  first('kva', [r('$_num\\s*kVA\\b')]);
  first('ratedW', [
    r('(?:Rated\\s+(?:Output\\s+)?Power|Output\\s+Power|Continuous\\s+Power)[^\\d\\n]{0,25}$_num\\s*(?:W|kW)\\b'),
    r('kVA\\s*/\\s*$_num\\s*W\\b'),
  ]);
  // Handle "3kW" style ratedW.
  final kwMatch = r('(?:Rated\\s+(?:Output\\s+)?Power|Output\\s+Power)[^\\d\\n]{0,25}$_num\\s*kW\\b').firstMatch(t);
  if (kwMatch != null) out['ratedW'] = _p(kwMatch.group(1)!) * 1000;
  first('surgeW', [r('(?:Surge|Peak)\\s+Power[^\\d\\n]{0,25}$_num\\s*(?:W|VA)\\b')]);
  first('maxPvV', [
    r('(?:Max(?:imum)?\\.?\\s+PV\\s+(?:Array\\s+)?(?:Open\\s+Circuit\\s+)?Voltage|PV\\s+Max\\.?\\s+Voltage|Max\\.?\\s+PV\\s+Input\\s+Voltage|Voc\\s+max)[^\\d\\n]{0,25}$_num\\s*V(?:DC)?\\b'),
  ]);
  first('maxPvW', [
    r('(?:Max(?:imum)?\\.?\\s+PV\\s+(?:Array\\s+)?(?:Input\\s+)?Power)[^\\d\\n]{0,25}$_num\\s*W\\b'),
  ]);
  first('maxChargeA', [
    r('(?:Max(?:imum)?\\.?\\s+(?:Solar|PV|MPPT)\\s+Charg(?:e|ing)\\s+Current)[^\\d\\n]{0,25}$_num\\s*A\\b'),
  ]);
  first('acChargeA', [
    r('(?:Max(?:imum)?\\.?\\s+(?:AC|Utility|Grid)\\s+Charg(?:e|ing)\\s+Current)[^\\d\\n]{0,25}$_num\\s*A\\b'),
  ]);
  first('inverterBatteryV', [
    r('(?:Battery\\s+(?:Rated\\s+)?Voltage|DC\\s+Input\\s+Voltage|Nominal\\s+Battery\\s+Voltage)[^\\d\\n]{0,20}$_num\\s*V(?:DC)?\\b'),
  ]);
  first('idleW', [r('(?:No[- ]load\\s+(?:Power|Consumption)|Idle\\s+(?:Power|Consumption))[^\\d\\n]{0,20}$_num\\s*W\\b')]);
  // Fridge label energy.
  first('kwhPerYear', [r('$_num\\s*kWh\\s*/\\s*(?:annum|year|yr|a)\\b')]);
  if (out.containsKey('kwhPerYear') && out['kwh'] == out['kwhPerYear']) {
    out.remove('kwh');
  }
  // If label shows kVA and W, W wins (ratedW already captured).
  return ParsedLabel(out);
}
