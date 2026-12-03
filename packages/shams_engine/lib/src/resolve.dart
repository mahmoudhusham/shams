import 'constants.dart';
import 'data.dart';
import 'explain.dart';
import 'models.dart';

/// Conservative defaults used when the user taps "I don't know".
class Defaults {
  static const panelW = 300.0; // smallest common size
  static const unitV = 12.0;
  static const unitAh = 100.0;
  static const lithiumUnitKWh = 1.28; // 12.8 V × 100 Ah
  static const acChargeA = 10.0;
  static const panelCount = 1;
}

class ResolvedPanelGroup {
  final int count;
  final double pmaxW;
  final double facingFactor;
  final double shadeFactor;
  final double ageingFactor;
  final double pmaxTempCoeff;
  final Facing facing;
  const ResolvedPanelGroup(this.count, this.pmaxW, this.facingFactor,
      this.shadeFactor, this.ageingFactor, this.pmaxTempCoeff, this.facing);
  double get kWp => count * pmaxW / 1000;
}

/// A profile with every unknown replaced by a conservative default. Each
/// default is recorded in [lines] (estimated = true).
class ResolvedSystem {
  final List<ResolvedPanelGroup> panels;
  final Chemistry chemistry;
  final double bankV;
  final double bankAh;
  final double bankWh; // label energy
  final double dod;
  final double health;
  final double idleW;
  final double? maxPvW;
  final double? maxChargeA;
  final Set<int> gridHours;
  final double gridChargeW;
  final List<Device> devices;
  final List<ExplainLine> lines;
  final EngineConstants c;

  const ResolvedSystem({
    required this.panels,
    required this.chemistry,
    required this.bankV,
    required this.bankAh,
    required this.bankWh,
    required this.dod,
    required this.health,
    required this.idleW,
    required this.maxPvW,
    required this.maxChargeA,
    required this.gridHours,
    required this.gridChargeW,
    required this.devices,
    required this.lines,
    required this.c,
  });

  double get kWp => panels.fold(0.0, (s, p) => s + p.kWp);

  /// Battery capacity today (Wh, after health).
  double get capacityWh => bankWh * health;

  /// Lowest allowed state of charge (Wh).
  double get floorWh => capacityWh * (1 - dod);

  /// Usable DC Wh from full.
  double get usableDcWh => capacityWh * dod;

  /// Usable AC Wh from full (after inverter).
  double get usableAcWh => usableDcWh * c.inverterEff;

  bool get isEstimate => lines.any((l) => l.estimated);

  ResolvedSystem withDevices(List<Device> d) => ResolvedSystem(
        panels: panels,
        chemistry: chemistry,
        bankV: bankV,
        bankAh: bankAh,
        bankWh: bankWh,
        dod: dod,
        health: health,
        idleW: idleW,
        maxPvW: maxPvW,
        maxChargeA: maxChargeA,
        gridHours: gridHours,
        gridChargeW: gridChargeW,
        devices: d,
        lines: lines,
        c: c,
      );

  ResolvedSystem withHealth(double h) => ResolvedSystem(
        panels: panels,
        chemistry: chemistry,
        bankV: bankV,
        bankAh: bankAh,
        bankWh: bankWh,
        dod: dod,
        health: h,
        idleW: idleW,
        maxPvW: maxPvW,
        maxChargeA: maxChargeA,
        gridHours: gridHours,
        gridChargeW: gridChargeW,
        devices: devices,
        lines: lines,
        c: c,
      );
}

/// Bank voltage and Ah from units and connection.
({double v, double ah, bool estimated}) bankGeometry(
    BatteryBank b, double? inverterV) {
  final lithium = b.chemistry.isLithium;
  var unitV = b.unitV ?? (lithium ? 12.8 : Defaults.unitV);
  double unitAh;
  if (b.unitAh != null) {
    unitAh = b.unitAh!;
  } else if (b.unitKWh != null) {
    unitAh = b.unitKWh! * 1000 / unitV;
  } else {
    unitAh = lithium
        ? Defaults.lithiumUnitKWh * 1000 / unitV
        : Defaults.unitAh;
  }
  final n = b.unitCount < 1 ? 1 : b.unitCount;
  switch (b.connection) {
    case BatteryConnection.series:
      return (v: unitV * n, ah: unitAh, estimated: false);
    case BatteryConnection.parallel:
      return (v: unitV, ah: unitAh * n, estimated: false);
    case BatteryConnection.both:
      final s = (b.seriesPerString ?? 2).clamp(1, n);
      final strings = n ~/ s;
      return (
        v: unitV * s,
        ah: unitAh * (strings < 1 ? 1 : strings),
        estimated: b.seriesPerString == null
      );
    case BatteryConnection.unknown:
      // Guess: match the inverter battery voltage if known, else series up
      // to 48 V. Energy (Wh) does not depend on this guess.
      if (inverterV != null && inverterV > 0) {
        final s = (inverterV / unitV).round().clamp(1, n);
        return (v: unitV * s, ah: unitAh * (n / s), estimated: true);
      }
      var s = n;
      while (unitV * s > 51.2 && s > 1) {
        s--;
      }
      while (n % s != 0 && s > 1) {
        s--;
      }
      return (v: unitV * s, ah: unitAh * (n / s), estimated: true);
  }
}

ResolvedSystem resolve(
  SystemProfile p, {
  EngineConstants c = EngineConstants.defaults,
  double? health,
  DateTime? now,
}) {
  final lines = <ExplainLine>[];
  final unknown = p.unknowns;

  // Panels
  final groups = <ResolvedPanelGroup>[];
  final panelList =
      p.panels.isEmpty ? [const PanelGroup(count: 1)] : p.panels;
  if (p.panels.isEmpty) {
    lines.add(const ExplainLine.assume('panelCount', value: 1));
  }
  for (final g in panelList) {
    final w = g.pmaxW ?? Defaults.panelW;
    if (g.pmaxW == null) {
      lines.add(const ExplainLine.assume('panelW', value: Defaults.panelW, unit: 'W'));
    }
    if (g.facing == Facing.unknown) {
      lines.add(ExplainLine.assume('facing', value: Facing.unknown.factor, text: 'unknown'));
    }
    if (g.shade == Shade.unknown) {
      lines.add(ExplainLine.assume('shade', value: Shade.unknown.factor, text: 'unknown'));
    }
    final age = g.ageYears ?? 0;
    if (g.ageYears == null) {
      lines.add(const ExplainLine.assume('panelAge', value: 0, unit: 'y'));
    }
    final ageing = (1 - c.panelAgeingPerYear * age).clamp(0.5, 1.0);
    final coeff = g.pmaxTempCoeff ?? c.defaultPmaxTempCoeff;
    groups.add(ResolvedPanelGroup(
        g.count, w, g.facing.factor, g.shade.factor, ageing, coeff, g.facing));
  }

  // Battery
  final b = p.battery;
  final chem = b.chemistry;
  if (chem == Chemistry.unknown) {
    lines.add(const ExplainLine.assume('chemistry', text: 'lead-acid'));
  }
  if (b.unitAh == null && b.unitKWh == null) {
    lines.add(ExplainLine.assume('batterySize',
        value: chem.isLithium ? Defaults.lithiumUnitKWh * 1000 : Defaults.unitAh,
        unit: chem.isLithium ? 'Wh' : 'Ah'));
  }
  final geo = bankGeometry(b, p.inverter.batteryV);
  if (geo.estimated) {
    lines.add(ExplainLine.assume('bankV', value: geo.v, unit: 'V'));
  }
  final bankWh = geo.v * geo.ah;
  final dod = chem.dod(c);
  final h = health ?? 1.0;
  if (health == null) {
    lines.add(const ExplainLine.assume('batteryHealth', value: 1.0));
  }

  // Inverter
  final inv = p.inverter;
  final idle = inv.idleW ?? c.defaultIdleW;
  if (inv.idleW == null) {
    lines.add(ExplainLine.assume('idleW', value: c.defaultIdleW, unit: 'W'));
  }

  // Grid
  final gridHours = <int>{};
  var gridChargeW = 0.0;
  final grid = p.grid;
  if (grid.availability == GridAvailability.fewHours ||
      grid.availability == GridAvailability.mostOfDay) {
    if (grid.hours != null && grid.hours!.isNotEmpty) {
      gridHours.addAll(grid.hours!);
    } else if (grid.availability == GridAvailability.mostOfDay) {
      gridHours.addAll([for (var i = 8; i < 20; i++) i]);
      lines.add(const ExplainLine.assume('gridHours', text: '08–20'));
    } else {
      // A few hours, unknown when: plan as if none (conservative).
      lines.add(const ExplainLine.assume('gridHours', text: 'none'));
    }
    if (grid.chargesBattery == true) {
      final a = inv.acChargeA ?? Defaults.acChargeA;
      if (inv.acChargeA == null) {
        lines.add(const ExplainLine.assume('acChargeA',
            value: Defaults.acChargeA, unit: 'A'));
      }
      gridChargeW = a * geo.v;
    }
  } else if (grid.availability == GridAvailability.unknown) {
    lines.add(const ExplainLine.assume('grid', text: 'none'));
  }
  if (unknown.isNotEmpty) {
    for (final k in unknown) {
      if (!lines.any((l) => l.key == k)) {
        lines.add(ExplainLine.assume(k));
      }
    }
  }

  return ResolvedSystem(
    panels: groups,
    chemistry: chem,
    bankV: geo.v,
    bankAh: geo.ah,
    bankWh: bankWh,
    dod: dod,
    health: h,
    idleW: idle,
    maxPvW: inv.maxPvW,
    maxChargeA: inv.maxChargeA,
    gridHours: gridHours,
    gridChargeW: gridChargeW,
    devices: p.devices,
    lines: lines,
    c: c,
  );
}

/// Chemistry data lookup with built-in fallback.
ChemistryData chemistryData(Chemistry chem,
        [Map<String, ChemistryData>? table]) =>
    (table ?? kDefaultChemistry)[chem.name] ?? kDefaultChemistry['unknown']!;
