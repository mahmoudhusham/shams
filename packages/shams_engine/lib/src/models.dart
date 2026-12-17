import 'constants.dart';

// ---------------------------------------------------------------- enums

enum Facing { south, flat, east, west, unknown }

enum Shade { none, some, lots, unknown }

enum Chemistry { flooded, gel, agm, lifepo4, unknown }

enum BatteryConnection { series, parallel, both, unknown }

enum BatteryLocation { coolRoom, hotRoom, roofOrShed, notSure }

enum TimeBlock { morning, afternoon, evening, night, allDay }

enum GridAvailability { never, fewHours, mostOfDay, unknown }

T _enum<T extends Enum>(List<T> values, Object? name, T fallback) {
  for (final v in values) {
    if (v.name == name) return v;
  }
  return fallback;
}

double? _d(Object? v) => (v as num?)?.toDouble();
int? _i(Object? v) => (v as num?)?.toInt();
DateTime? _dt(Object? v) => v == null ? null : DateTime.tryParse(v as String);

extension FacingX on Facing {
  /// Facing factor (offline climatology path only — the forecast already uses
  /// the facing's azimuth). Unknown is treated like east/west (conservative).
  double get factor => switch (this) {
        Facing.south => 1.0,
        Facing.flat => 0.95,
        Facing.east || Facing.west || Facing.unknown => 0.85,
      };

  /// Facing used to request the forecast (unknown → flat).
  Facing get forecastFacing => this == Facing.unknown ? Facing.flat : this;
}

extension ShadeX on Shade {
  double get factor => switch (this) {
        Shade.none => 1.0,
        Shade.some || Shade.unknown => 0.8,
        Shade.lots => 0.5,
      };
}

extension ChemistryX on Chemistry {
  bool get isLithium => this == Chemistry.lifepo4;
  bool get isLeadAcid => !isLithium;
  double dod(EngineConstants c) => switch (this) {
        Chemistry.lifepo4 => c.dodLifepo4,
        Chemistry.unknown => c.dodUnknown,
        _ => c.dodLeadAcid,
      };
}

extension BatteryLocationX on BatteryLocation {
  /// °C above area monthly mean air temperature.
  double get offsetC => switch (this) {
        BatteryLocation.coolRoom => 0,
        BatteryLocation.hotRoom => 5,
        BatteryLocation.roofOrShed => 10,
        BatteryLocation.notSure => 5,
      };
}

extension TimeBlockX on TimeBlock {
  /// Hour the device starts within this block. A device runs `hours`
  /// contiguously from this anchor (wrapping past midnight).
  int get anchorHour => switch (this) {
        TimeBlock.morning => 6,
        TimeBlock.afternoon => 12,
        TimeBlock.evening => 17,
        TimeBlock.night => 20,
        TimeBlock.allDay => 0,
      };
}

// ---------------------------------------------------------------- panels

class PanelGroup {
  final int count;
  final double? pmaxW; // null = "I don't know"
  final Facing facing;
  final Shade shade;
  final double? ageYears;
  final double? vocV;
  final double? pmaxTempCoeff; // fraction per °C, e.g. -0.0035
  final double? vocTempCoeff;

  /// How many panels are connected in one row (series). Needed only for the
  /// over-voltage safety check.
  final int? panelsInSeries;

  const PanelGroup({
    required this.count,
    this.pmaxW,
    this.facing = Facing.unknown,
    this.shade = Shade.unknown,
    this.ageYears,
    this.vocV,
    this.pmaxTempCoeff,
    this.vocTempCoeff,
    this.panelsInSeries,
  });

  PanelGroup copyWith({
    int? count,
    double? pmaxW,
    bool clearPmax = false,
    Facing? facing,
    Shade? shade,
    double? ageYears,
    double? vocV,
    double? pmaxTempCoeff,
    double? vocTempCoeff,
    int? panelsInSeries,
    bool clearSeries = false,
  }) =>
      PanelGroup(
        count: count ?? this.count,
        pmaxW: clearPmax ? null : (pmaxW ?? this.pmaxW),
        facing: facing ?? this.facing,
        shade: shade ?? this.shade,
        ageYears: ageYears ?? this.ageYears,
        vocV: vocV ?? this.vocV,
        pmaxTempCoeff: pmaxTempCoeff ?? this.pmaxTempCoeff,
        vocTempCoeff: vocTempCoeff ?? this.vocTempCoeff,
        panelsInSeries:
            clearSeries ? null : (panelsInSeries ?? this.panelsInSeries),
      );

  Map<String, dynamic> toJson() => {
        'count': count,
        'pmaxW': pmaxW,
        'facing': facing.name,
        'shade': shade.name,
        'ageYears': ageYears,
        'vocV': vocV,
        'pmaxTempCoeff': pmaxTempCoeff,
        'vocTempCoeff': vocTempCoeff,
        'panelsInSeries': panelsInSeries,
      };

  factory PanelGroup.fromJson(Map<String, dynamic> j) => PanelGroup(
        count: _i(j['count']) ?? 1,
        pmaxW: _d(j['pmaxW']),
        facing: _enum(Facing.values, j['facing'], Facing.unknown),
        shade: _enum(Shade.values, j['shade'], Shade.unknown),
        ageYears: _d(j['ageYears']),
        vocV: _d(j['vocV']),
        pmaxTempCoeff: _d(j['pmaxTempCoeff']),
        vocTempCoeff: _d(j['vocTempCoeff']),
        panelsInSeries: _i(j['panelsInSeries']),
      );
}

// ---------------------------------------------------------------- battery

class BatteryBank {
  final Chemistry chemistry;
  final double? unitV;
  final double? unitAh;

  /// Lithium units are often sold by kWh.
  final double? unitKWh;
  final int unitCount;
  final BatteryConnection connection;

  /// For "both" (series-parallel): units per series string.
  final int? seriesPerString;
  final double? weightKgPerUnit;

  /// Printed Wh/kWh on the label (for the label-consistency check).
  final double? labelWhPerUnit;
  final DateTime? installDate;
  final BatteryLocation location;
  final bool locationAnswered;
  final bool mixedOldNew;

  /// Datasheet overrides.
  final double? ratedCycles;
  final double? ratedCyclesDod;
  final double? calendarYears;

  const BatteryBank({
    this.chemistry = Chemistry.unknown,
    this.unitV,
    this.unitAh,
    this.unitKWh,
    this.unitCount = 1,
    this.connection = BatteryConnection.unknown,
    this.seriesPerString,
    this.weightKgPerUnit,
    this.labelWhPerUnit,
    this.installDate,
    this.location = BatteryLocation.notSure,
    this.locationAnswered = false,
    this.mixedOldNew = false,
    this.ratedCycles,
    this.ratedCyclesDod,
    this.calendarYears,
  });

  BatteryBank copyWith({
    Chemistry? chemistry,
    double? unitV,
    double? unitAh,
    double? unitKWh,
    int? unitCount,
    BatteryConnection? connection,
    int? seriesPerString,
    double? weightKgPerUnit,
    double? labelWhPerUnit,
    DateTime? installDate,
    BatteryLocation? location,
    bool? locationAnswered,
    bool? mixedOldNew,
    bool clearSize = false,
  }) =>
      BatteryBank(
        chemistry: chemistry ?? this.chemistry,
        unitV: unitV ?? this.unitV,
        unitAh: clearSize ? null : (unitAh ?? this.unitAh),
        unitKWh: clearSize ? null : (unitKWh ?? this.unitKWh),
        unitCount: unitCount ?? this.unitCount,
        connection: connection ?? this.connection,
        seriesPerString: seriesPerString ?? this.seriesPerString,
        weightKgPerUnit: weightKgPerUnit ?? this.weightKgPerUnit,
        labelWhPerUnit: labelWhPerUnit ?? this.labelWhPerUnit,
        installDate: installDate ?? this.installDate,
        location: location ?? this.location,
        locationAnswered: locationAnswered ?? this.locationAnswered,
        mixedOldNew: mixedOldNew ?? this.mixedOldNew,
        ratedCycles: ratedCycles,
        ratedCyclesDod: ratedCyclesDod,
        calendarYears: calendarYears,
      );

  Map<String, dynamic> toJson() => {
        'chemistry': chemistry.name,
        'unitV': unitV,
        'unitAh': unitAh,
        'unitKWh': unitKWh,
        'unitCount': unitCount,
        'connection': connection.name,
        'seriesPerString': seriesPerString,
        'weightKgPerUnit': weightKgPerUnit,
        'labelWhPerUnit': labelWhPerUnit,
        'installDate': installDate?.toIso8601String(),
        'location': location.name,
        'locationAnswered': locationAnswered,
        'mixedOldNew': mixedOldNew,
        'ratedCycles': ratedCycles,
        'ratedCyclesDod': ratedCyclesDod,
        'calendarYears': calendarYears,
      };

  factory BatteryBank.fromJson(Map<String, dynamic> j) => BatteryBank(
        chemistry: _enum(Chemistry.values, j['chemistry'], Chemistry.unknown),
        unitV: _d(j['unitV']),
        unitAh: _d(j['unitAh']),
        unitKWh: _d(j['unitKWh']),
        unitCount: _i(j['unitCount']) ?? 1,
        connection: _enum(
            BatteryConnection.values, j['connection'], BatteryConnection.unknown),
        seriesPerString: _i(j['seriesPerString']),
        weightKgPerUnit: _d(j['weightKgPerUnit']),
        labelWhPerUnit: _d(j['labelWhPerUnit']),
        installDate: _dt(j['installDate']),
        location: _enum(
            BatteryLocation.values, j['location'], BatteryLocation.notSure),
        locationAnswered: j['locationAnswered'] == true,
        mixedOldNew: j['mixedOldNew'] == true,
        ratedCycles: _d(j['ratedCycles']),
        ratedCyclesDod: _d(j['ratedCyclesDod']),
        calendarYears: _d(j['calendarYears']),
      );
}

// ---------------------------------------------------------------- inverter

class Inverter {
  final double? ratedW;
  final double? surgeW;
  final double? batteryV;
  final double? maxPvV;
  final double? maxPvW;
  final double? maxChargeA;
  final double? idleW;
  final double? acChargeA;

  const Inverter({
    this.ratedW,
    this.surgeW,
    this.batteryV,
    this.maxPvV,
    this.maxPvW,
    this.maxChargeA,
    this.idleW,
    this.acChargeA,
  });

  bool get isEmpty =>
      ratedW == null &&
      surgeW == null &&
      batteryV == null &&
      maxPvV == null &&
      maxPvW == null &&
      maxChargeA == null &&
      idleW == null &&
      acChargeA == null;

  Map<String, dynamic> toJson() => {
        'ratedW': ratedW,
        'surgeW': surgeW,
        'batteryV': batteryV,
        'maxPvV': maxPvV,
        'maxPvW': maxPvW,
        'maxChargeA': maxChargeA,
        'idleW': idleW,
        'acChargeA': acChargeA,
      };

  factory Inverter.fromJson(Map<String, dynamic> j) => Inverter(
        ratedW: _d(j['ratedW']),
        surgeW: _d(j['surgeW']),
        batteryV: _d(j['batteryV']),
        maxPvV: _d(j['maxPvV']),
        maxPvW: _d(j['maxPvW']),
        maxChargeA: _d(j['maxChargeA']),
        idleW: _d(j['idleW']),
        acChargeA: _d(j['acChargeA']),
      );
}

// ---------------------------------------------------------------- devices

class Device {
  final String id;

  /// Appliance id from appliances.csv (for the translated name), or 'custom'.
  final String kind;
  final String? customName;
  final double watts;
  final int qty;
  final TimeBlock block;
  final double hours;

  /// Duty cycle for cycling loads (fridge, freezer, AC). 1.0 = always on
  /// while running. Null for fridges means "seasonal default".
  final double? duty;
  final bool isFridge;
  final bool isMotor;

  /// Fridge label energy (kWh/year), if printed.
  final double? kwhPerYear;

  /// What-if toggle (Home screen).
  final bool on;

  /// What-if quantity override (e.g. 1 fan instead of 2).
  final int? whatIfQty;

  const Device({
    required this.id,
    required this.kind,
    this.customName,
    required this.watts,
    this.qty = 1,
    this.block = TimeBlock.evening,
    this.hours = 1,
    this.duty,
    this.isFridge = false,
    this.isMotor = false,
    this.kwhPerYear,
    this.on = true,
    this.whatIfQty,
  });

  int get activeQty => on ? (whatIfQty ?? qty) : 0;

  /// Effective duty for this month (1-12).
  double dutyFor(int month) {
    if (duty != null) return duty!;
    if (isFridge) return (month >= 4 && month <= 9) ? 0.5 : 0.4;
    return 1.0;
  }

  /// Average running W per unit while scheduled (cycling × duty), or from the
  /// fridge label kWh/year.
  double avgWPerUnit(int month) {
    if (kwhPerYear != null && kwhPerYear! > 0) {
      return kwhPerYear! * 1000 / 8760 * (24 / hours.clamp(0.1, 24));
    }
    return watts * dutyFor(month);
  }

  double dailyWh(int month) => avgWPerUnit(month) * activeQty * hours;

  double get surgeWPerUnit => isMotor ? watts * 3 : watts;

  Device copyWith({
    double? watts,
    int? qty,
    TimeBlock? block,
    double? hours,
    double? duty,
    double? kwhPerYear,
    bool? on,
    int? whatIfQty,
    bool clearWhatIf = false,
    String? customName,
  }) =>
      Device(
        id: id,
        kind: kind,
        customName: customName ?? this.customName,
        watts: watts ?? this.watts,
        qty: qty ?? this.qty,
        block: block ?? this.block,
        hours: hours ?? this.hours,
        duty: duty ?? this.duty,
        isFridge: isFridge,
        isMotor: isMotor,
        kwhPerYear: kwhPerYear ?? this.kwhPerYear,
        on: on ?? this.on,
        whatIfQty: clearWhatIf ? null : (whatIfQty ?? this.whatIfQty),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'customName': customName,
        'watts': watts,
        'qty': qty,
        'block': block.name,
        'hours': hours,
        'duty': duty,
        'isFridge': isFridge,
        'isMotor': isMotor,
        'kwhPerYear': kwhPerYear,
      };

  factory Device.fromJson(Map<String, dynamic> j) => Device(
        id: j['id'] as String,
        kind: j['kind'] as String? ?? 'custom',
        customName: j['customName'] as String?,
        watts: _d(j['watts']) ?? 0,
        qty: _i(j['qty']) ?? 1,
        block: _enum(TimeBlock.values, j['block'], TimeBlock.evening),
        hours: _d(j['hours']) ?? 1,
        duty: _d(j['duty']),
        isFridge: j['isFridge'] == true,
        isMotor: j['isMotor'] == true,
        kwhPerYear: _d(j['kwhPerYear']),
      );
}

// ---------------------------------------------------------------- grid

class GridSupply {
  final GridAvailability availability;

  /// Hours of the day (0–23) when grid/generator is usually on.
  final List<int>? hours;
  final bool? chargesBattery;

  const GridSupply({
    this.availability = GridAvailability.unknown,
    this.hours,
    this.chargesBattery,
  });

  Map<String, dynamic> toJson() => {
        'availability': availability.name,
        'hours': hours,
        'chargesBattery': chargesBattery,
      };

  factory GridSupply.fromJson(Map<String, dynamic> j) => GridSupply(
        availability: _enum(GridAvailability.values, j['availability'],
            GridAvailability.unknown),
        hours: (j['hours'] as List?)?.map((e) => (e as num).toInt()).toList(),
        chargesBattery: j['chargesBattery'] as bool?,
      );
}

// ---------------------------------------------------------------- records

class BatteryTestRecord {
  final DateTime date;
  final double ratio;
  final String outcome; // consistent | wornOrOptimistic | muchLess | inconclusive
  final double deliveredWh;
  final double hours;

  /// Taken before the earliest valid day: shown as "early result: test again
  /// from [validFrom]", never replaces battery_health, never shared.
  final bool early;
  final DateTime? validFrom;

  /// Cutoff check: low | normal | high | notChecked.
  final String cutoff;
  final double? switchOffV;

  /// Where the load watts came from: inverter | meter | labels.
  final String loadSource;
  final double? avgLoadW;

  /// Bank at the time of the test (for the anonymous share).
  final String? chemistry;
  final double? bankV;
  final double? labelWh;

  const BatteryTestRecord(
      {required this.date,
      required this.ratio,
      required this.outcome,
      required this.deliveredWh,
      required this.hours,
      this.early = false,
      this.validFrom,
      this.cutoff = 'notChecked',
      this.switchOffV,
      this.loadSource = 'inverter',
      this.avgLoadW,
      this.chemistry,
      this.bankV,
      this.labelWh});

  /// Counts for this household: a real ratio, not inconclusive, not early.
  bool get counts => !ratio.isNaN && outcome != 'inconclusive' && !early;

  Map<String, dynamic> toJson() => {
        'date': date.toIso8601String(),
        'ratio': ratio.isNaN ? null : ratio,
        'outcome': outcome,
        'deliveredWh': deliveredWh,
        'hours': hours,
        'early': early,
        'validFrom': validFrom?.toIso8601String(),
        'cutoff': cutoff,
        'switchOffV': switchOffV,
        'loadSource': loadSource,
        'avgLoadW': avgLoadW,
        'chemistry': chemistry,
        'bankV': bankV,
        'labelWh': labelWh,
      };
  factory BatteryTestRecord.fromJson(Map<String, dynamic> j) =>
      BatteryTestRecord(
        date: DateTime.parse(j['date'] as String),
        ratio: _d(j['ratio']) ?? double.nan,
        outcome: j['outcome'] as String,
        deliveredWh: _d(j['deliveredWh']) ?? 0,
        hours: _d(j['hours']) ?? 0,
        early: j['early'] == true,
        validFrom: _dt(j['validFrom']),
        cutoff: j['cutoff'] as String? ?? 'notChecked',
        switchOffV: _d(j['switchOffV']),
        loadSource: j['loadSource'] as String? ?? 'inverter',
        avgLoadW: _d(j['avgLoadW']),
        chemistry: j['chemistry'] as String?,
        bankV: _d(j['bankV']),
        labelWh: _d(j['labelWh']),
      );
}

class DailyLog {
  final DateTime date;
  final double actualKWh;
  final double predictedKWh;

  /// Sky-dust and temperature factors used in the prediction (so the
  /// learner can remove them).
  final double skyDustFactor;
  final double deltaAod;
  const DailyLog(
      {required this.date,
      required this.actualKWh,
      required this.predictedKWh,
      this.skyDustFactor = 1.0,
      this.deltaAod = 0});
  double get ratio => predictedKWh <= 0 ? 1.0 : actualKWh / predictedKWh;
  Map<String, dynamic> toJson() => {
        'date': date.toIso8601String(),
        'actualKWh': actualKWh,
        'predictedKWh': predictedKWh,
        'skyDustFactor': skyDustFactor,
        'deltaAod': deltaAod,
      };
  factory DailyLog.fromJson(Map<String, dynamic> j) => DailyLog(
        date: DateTime.parse(j['date'] as String),
        actualKWh: _d(j['actualKWh'])!,
        predictedKWh: _d(j['predictedKWh'])!,
        skyDustFactor: _d(j['skyDustFactor']) ?? 1,
        deltaAod: _d(j['deltaAod']) ?? 0,
      );
}

class CleanlinessState {
  final double value;
  final DateTime asOf;

  /// Kalman variance of the estimate.
  final double variance;
  final DateTime? lastCleaned;
  const CleanlinessState(
      {required this.value,
      required this.asOf,
      this.variance = 0.0004,
      this.lastCleaned});
  Map<String, dynamic> toJson() => {
        'value': value,
        'asOf': asOf.toIso8601String(),
        'variance': variance,
        'lastCleaned': lastCleaned?.toIso8601String(),
      };
  factory CleanlinessState.fromJson(Map<String, dynamic> j) => CleanlinessState(
        value: _d(j['value']) ?? 1,
        asOf: DateTime.parse(j['asOf'] as String),
        variance: _d(j['variance']) ?? 0.0004,
        lastCleaned: _dt(j['lastCleaned']),
      );
}

// ---------------------------------------------------------------- profile

class SystemProfile {
  final String id;
  final String name;
  final String? areaId;
  final List<PanelGroup> panels;
  final BatteryBank battery;
  final Inverter inverter;
  final List<Device> devices;
  final GridSupply grid;
  final CleanlinessState? cleanliness;
  final List<BatteryTestRecord> batteryTests;
  final List<DailyLog> dailyLogs;

  /// Fields the user answered with "I don't know".
  final Set<String> unknowns;

  /// Set when the system came from an installer QR code: the battery-test
  /// day counter starts here and any typed install date is ignored. The
  /// family database never stores the installer's name or ID.
  final DateTime? importedAt;

  /// When the battery was first added (fallback day counter).
  final DateTime? batteryAddedAt;

  const SystemProfile({
    required this.id,
    required this.name,
    this.areaId,
    this.panels = const [],
    this.battery = const BatteryBank(),
    this.inverter = const Inverter(),
    this.devices = const [],
    this.grid = const GridSupply(),
    this.cleanliness,
    this.batteryTests = const [],
    this.dailyLogs = const [],
    this.unknowns = const {},
    this.importedAt,
    this.batteryAddedAt,
  });

  SystemProfile copyWith({
    String? name,
    String? areaId,
    List<PanelGroup>? panels,
    BatteryBank? battery,
    Inverter? inverter,
    List<Device>? devices,
    GridSupply? grid,
    CleanlinessState? cleanliness,
    List<BatteryTestRecord>? batteryTests,
    List<DailyLog>? dailyLogs,
    Set<String>? unknowns,
    DateTime? importedAt,
    DateTime? batteryAddedAt,
  }) =>
      SystemProfile(
        id: id,
        name: name ?? this.name,
        areaId: areaId ?? this.areaId,
        panels: panels ?? this.panels,
        battery: battery ?? this.battery,
        inverter: inverter ?? this.inverter,
        devices: devices ?? this.devices,
        grid: grid ?? this.grid,
        cleanliness: cleanliness ?? this.cleanliness,
        batteryTests: batteryTests ?? this.batteryTests,
        dailyLogs: dailyLogs ?? this.dailyLogs,
        unknowns: unknowns ?? this.unknowns,
        importedAt: importedAt ?? this.importedAt,
        batteryAddedAt: batteryAddedAt ?? this.batteryAddedAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'areaId': areaId,
        'panels': panels.map((e) => e.toJson()).toList(),
        'battery': battery.toJson(),
        'inverter': inverter.toJson(),
        'devices': devices.map((e) => e.toJson()).toList(),
        'grid': grid.toJson(),
        'cleanliness': cleanliness?.toJson(),
        'batteryTests': batteryTests.map((e) => e.toJson()).toList(),
        'dailyLogs': dailyLogs.map((e) => e.toJson()).toList(),
        'unknowns': unknowns.toList(),
        'importedAt': importedAt?.toIso8601String(),
        'batteryAddedAt': batteryAddedAt?.toIso8601String(),
      };

  factory SystemProfile.fromJson(Map<String, dynamic> j) => SystemProfile(
        id: j['id'] as String,
        name: j['name'] as String? ?? 'Home',
        areaId: j['areaId'] as String?,
        panels: ((j['panels'] as List?) ?? [])
            .map((e) => PanelGroup.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        battery: BatteryBank.fromJson(
            Map<String, dynamic>.from(j['battery'] as Map? ?? {})),
        inverter: Inverter.fromJson(
            Map<String, dynamic>.from(j['inverter'] as Map? ?? {})),
        devices: ((j['devices'] as List?) ?? [])
            .map((e) => Device.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        grid: GridSupply.fromJson(
            Map<String, dynamic>.from(j['grid'] as Map? ?? {})),
        cleanliness: j['cleanliness'] == null
            ? null
            : CleanlinessState.fromJson(
                Map<String, dynamic>.from(j['cleanliness'] as Map)),
        batteryTests: ((j['batteryTests'] as List?) ?? [])
            .map((e) => BatteryTestRecord.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        dailyLogs: ((j['dailyLogs'] as List?) ?? [])
            .map((e) => DailyLog.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        unknowns: ((j['unknowns'] as List?) ?? []).cast<String>().toSet(),
        importedAt: _dt(j['importedAt']),
        batteryAddedAt: _dt(j['batteryAddedAt']),
      );
}
