import 'constants.dart';
import 'models.dart';
import 'resolve.dart';
import 'safety.dart';
import 'sizing.dart';

/// An installer's offer (no prices — Shams never handles prices).
class Quote {
  final int? panelCount;
  final double? panelW;
  final double? panelVoc;
  final int? panelsInSeries;
  final Chemistry chemistry;
  final double? batteryV;
  final double? batteryAh;
  final double? batteryKWh;
  final int? batteryCount;
  final BatteryConnection connection;
  final double? inverterW;
  final double? inverterSurgeW;
  final double? inverterBatteryV;
  final double? inverterMaxPvV;
  const Quote({
    this.panelCount,
    this.panelW,
    this.panelVoc,
    this.panelsInSeries,
    this.chemistry = Chemistry.unknown,
    this.batteryV,
    this.batteryAh,
    this.batteryKWh,
    this.batteryCount,
    this.connection = BatteryConnection.unknown,
    this.inverterW,
    this.inverterSurgeW,
    this.inverterBatteryV,
    this.inverterMaxPvV,
  });
}

enum QuoteVerdict { enough, tooSmall, larger, unknown }

class QuoteLine {
  final String item; // panels | battery | inverter
  final double recommended;
  final double? offered;
  final String unit;
  final QuoteVerdict verdict;
  const QuoteLine(this.item, this.recommended, this.offered, this.unit, this.verdict);
}

class QuoteCheck {
  final List<QuoteLine> lines;
  final List<SafetyCheck> safety;
  const QuoteCheck(this.lines, this.safety);
}

QuoteVerdict _v(double? offered, double rec) {
  if (offered == null) return QuoteVerdict.unknown;
  if (offered < rec * 0.95) return QuoteVerdict.tooSmall;
  if (offered > rec * 1.8) return QuoteVerdict.larger;
  return QuoteVerdict.enough;
}

/// Compare an offer with what the household's devices need.
QuoteCheck checkQuote(
  Quote q,
  SystemProfile household, {
  required double worstSunHours,
  required double worstMonthTempC,
  required double? coldestMorningC,
  required int month,
  EngineConstants c = EngineConstants.defaults,
}) {
  final profile = SystemProfile(
    id: 'quote',
    name: 'quote',
    areaId: household.areaId,
    panels: [
      PanelGroup(
          count: q.panelCount ?? 1,
          pmaxW: q.panelW,
          facing: household.panels.isEmpty ? Facing.south : household.panels.first.facing,
          shade: household.panels.isEmpty ? Shade.none : household.panels.first.shade,
          vocV: q.panelVoc,
          panelsInSeries: q.panelsInSeries)
    ],
    battery: BatteryBank(
        chemistry: q.chemistry,
        unitV: q.batteryV,
        unitAh: q.batteryAh,
        unitKWh: q.batteryKWh,
        unitCount: q.batteryCount ?? 1,
        connection: q.connection),
    inverter: Inverter(
        ratedW: q.inverterW,
        surgeW: q.inverterSurgeW,
        batteryV: q.inverterBatteryV,
        maxPvV: q.inverterMaxPvV,
        idleW: household.inverter.idleW),
    devices: household.devices,
  );
  final sys = resolve(profile, c: c);
  final s = sizing(sys,
      worstSunHours: worstSunHours, worstMonthTempC: worstMonthTempC, month: month);
  final offeredKWp = (q.panelCount != null && q.panelW != null)
      ? q.panelCount! * q.panelW! / 1000
      : null;
  final offeredWh = (q.batteryCount != null &&
          (q.batteryKWh != null || (q.batteryV != null && q.batteryAh != null)))
      ? sys.bankWh
      : null;
  final peak = peakRunningW(household.devices);
  final recInverter = peak * 1.25;
  return QuoteCheck([
    QuoteLine('panels', s.neededKWp.value, offeredKWp, 'kWp', _v(offeredKWp, s.neededKWp.value)),
    QuoteLine('battery', s.neededBankWh.value / 1000,
        offeredWh == null ? null : offeredWh / 1000, 'kWh',
        _v(offeredWh == null ? null : offeredWh / 1000, s.neededBankWh.value / 1000)),
    QuoteLine('inverter', recInverter / 1000,
        q.inverterW == null ? null : q.inverterW! / 1000, 'kW',
        _v(q.inverterW == null ? null : q.inverterW! / 1000, recInverter / 1000)),
  ], allSafetyChecks(profile, coldestMorningC: coldestMorningC, bankV: sys.bankV, c: c));
}
