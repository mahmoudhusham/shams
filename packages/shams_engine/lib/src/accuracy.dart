import 'models.dart';

/// One item of the accuracy meter.
class AccuracyItem {
  final String key; // translated by the app
  final int weight; // impact
  final bool done;

  /// Where to go to fix it (route name for the app).
  final String route;
  const AccuracyItem(this.key, this.weight, this.done, this.route);
}

class AccuracyReport {
  final int percent;
  final List<AccuracyItem> items;
  const AccuracyReport(this.percent, this.items);

  /// Missing inputs, highest impact first.
  List<AccuracyItem> get missing =>
      items.where((i) => !i.done).toList()..sort((a, b) => b.weight.compareTo(a.weight));
}

/// "Your plan is 60% accurate — add your inverter label to improve it."
AccuracyReport accuracyReport(SystemProfile p, {required bool hasForecast}) {
  final g = p.panels.isEmpty ? null : p.panels.first;
  final b = p.battery;
  final inv = p.inverter;
  final items = <AccuracyItem>[
    AccuracyItem('acc.area', 10, p.areaId != null, 'quickstart'),
    AccuracyItem('acc.panelSize', 10, g?.pmaxW != null, 'panelLabel'),
    AccuracyItem('acc.batteryType', 8, b.chemistry != Chemistry.unknown, 'batteryDetails'),
    AccuracyItem('acc.batterySize', 10, b.unitAh != null || b.unitKWh != null, 'batteryDetails'),
    AccuracyItem('acc.batteryTest', 12,
        p.batteryTests.any((t) => !t.ratio.isNaN), 'batteryTest'),
    AccuracyItem('acc.inverterLabel', 9,
        inv.ratedW != null && inv.batteryV != null && inv.maxPvV != null, 'inverterLabel'),
    AccuracyItem('acc.facing', 6,
        g != null && g.facing != Facing.unknown && g.shade != Shade.unknown, 'quickstart'),
    AccuracyItem('acc.batteryAge', 6, b.installDate != null, 'batteryDetails'),
    AccuracyItem('acc.batteryLocation', 3, b.locationAnswered, 'batteryDetails'),
    AccuracyItem('acc.panelStrings', 5,
        g?.panelsInSeries != null && g?.vocV != null, 'panelLabel'),
    AccuracyItem('acc.grid', 5, p.grid.availability != GridAvailability.unknown, 'grid'),
    AccuracyItem('acc.devices', 6, p.devices.isNotEmpty, 'devices'),
    AccuracyItem('acc.forecast', 5, hasForecast, 'home'),
    AccuracyItem('acc.dailyLogs', 5, p.dailyLogs.length >= 3, 'dailyLog'),
  ];
  final total = items.fold<int>(0, (s, i) => s + i.weight);
  final got = items.where((i) => i.done).fold<int>(0, (s, i) => s + i.weight);
  return AccuracyReport((got * 100 / total).round(), items);
}
