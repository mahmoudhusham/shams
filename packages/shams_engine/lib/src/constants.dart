/// Engine constants. All are editable in Settings and always listed in the
/// "how was this calculated?" view.
class EngineConstants {
  /// Wiring, mismatch and controller losses. Temperature, panel dirt and dust
  /// in the air are modelled separately.
  final double systemLoss;
  final double inverterEff;

  /// Max depth of discharge per chemistry family.
  final double dodLeadAcid;
  final double dodLifepo4;
  final double dodUnknown;

  /// Panel ageing, fraction lost per year of age.
  final double panelAgeingPerYear;

  /// Cell temperature = air + this, while the sun is up (rough NOCT).
  final double cellTempRise;

  /// Default Pmax temperature coefficient (fraction per °C) when no label.
  final double defaultPmaxTempCoeff;

  /// Default Voc temperature coefficient (fraction per °C) when no label.
  final double defaultVocTempCoeff;

  /// Inverter idle draw when unknown (W).
  final double defaultIdleW;

  /// Dust-in-sky slope: factor = clamp(1 − slope × max(0, ΔAOD), floor, 1).
  final double dustSlope;
  final double dustFloor;

  /// Soiling.
  final double soilingPerDay;
  final double stormSoilingLoss;
  final double dustStormThreshold; // µg/m³ daily max `dust`
  final double rainCleanMm;

  /// Average panel cleanliness assumed for sizing.
  final double sizingAvgCleanliness;

  /// Battery: health at end of life, low-battery alarm discharge fraction.
  final double endOfLifeHealth;
  final double alarmDischargeFraction;

  /// Motor surge multiplier.
  final double motorSurgeFactor;

  const EngineConstants({
    this.systemLoss = 0.90,
    this.inverterEff = 0.90,
    this.dodLeadAcid = 0.5,
    this.dodLifepo4 = 0.8,
    this.dodUnknown = 0.5,
    this.panelAgeingPerYear = 0.007,
    this.cellTempRise = 25,
    this.defaultPmaxTempCoeff = -0.0040,
    this.defaultVocTempCoeff = -0.0030,
    this.defaultIdleW = 35,
    this.dustSlope = 0.35,
    this.dustFloor = 0.5,
    this.soilingPerDay = 0.004,
    this.stormSoilingLoss = 0.15,
    this.dustStormThreshold = 500,
    this.rainCleanMm = 5,
    this.sizingAvgCleanliness = 0.94,
    this.endOfLifeHealth = 0.80,
    this.alarmDischargeFraction = 0.9,
    this.motorSurgeFactor = 3,
  });

  static const defaults = EngineConstants();

  /// Editable ranges shown in Settings (min, max).
  static const Map<String, List<double>> editableRanges = {
    'systemLoss': [0.6, 1.0],
    'inverterEff': [0.7, 1.0],
    'dodLeadAcid': [0.2, 0.8],
    'dodLifepo4': [0.5, 0.95],
    'soilingPerDay': [0.002, 0.010],
    'dustSlope': [0.0, 1.0],
    'dustStormThreshold': [100, 3000],
    'defaultIdleW': [5, 200],
  };

  Map<String, double> toJson() => {
        'systemLoss': systemLoss,
        'inverterEff': inverterEff,
        'dodLeadAcid': dodLeadAcid,
        'dodLifepo4': dodLifepo4,
        'dodUnknown': dodUnknown,
        'panelAgeingPerYear': panelAgeingPerYear,
        'cellTempRise': cellTempRise,
        'defaultPmaxTempCoeff': defaultPmaxTempCoeff,
        'defaultVocTempCoeff': defaultVocTempCoeff,
        'defaultIdleW': defaultIdleW,
        'dustSlope': dustSlope,
        'dustFloor': dustFloor,
        'soilingPerDay': soilingPerDay,
        'stormSoilingLoss': stormSoilingLoss,
        'dustStormThreshold': dustStormThreshold,
        'rainCleanMm': rainCleanMm,
        'sizingAvgCleanliness': sizingAvgCleanliness,
        'endOfLifeHealth': endOfLifeHealth,
        'alarmDischargeFraction': alarmDischargeFraction,
        'motorSurgeFactor': motorSurgeFactor,
      };

  factory EngineConstants.fromJson(Map<String, dynamic> j) {
    double g(String k, double d) => (j[k] as num?)?.toDouble() ?? d;
    const d = EngineConstants.defaults;
    return EngineConstants(
      systemLoss: g('systemLoss', d.systemLoss),
      inverterEff: g('inverterEff', d.inverterEff),
      dodLeadAcid: g('dodLeadAcid', d.dodLeadAcid),
      dodLifepo4: g('dodLifepo4', d.dodLifepo4),
      dodUnknown: g('dodUnknown', d.dodUnknown),
      panelAgeingPerYear: g('panelAgeingPerYear', d.panelAgeingPerYear),
      cellTempRise: g('cellTempRise', d.cellTempRise),
      defaultPmaxTempCoeff: g('defaultPmaxTempCoeff', d.defaultPmaxTempCoeff),
      defaultVocTempCoeff: g('defaultVocTempCoeff', d.defaultVocTempCoeff),
      defaultIdleW: g('defaultIdleW', d.defaultIdleW),
      dustSlope: g('dustSlope', d.dustSlope),
      dustFloor: g('dustFloor', d.dustFloor),
      soilingPerDay: g('soilingPerDay', d.soilingPerDay),
      stormSoilingLoss: g('stormSoilingLoss', d.stormSoilingLoss),
      dustStormThreshold: g('dustStormThreshold', d.dustStormThreshold),
      rainCleanMm: g('rainCleanMm', d.rainCleanMm),
      sizingAvgCleanliness: g('sizingAvgCleanliness', d.sizingAvgCleanliness),
      endOfLifeHealth: g('endOfLifeHealth', d.endOfLifeHealth),
      alarmDischargeFraction:
          g('alarmDischargeFraction', d.alarmDischargeFraction),
      motorSurgeFactor: g('motorSurgeFactor', d.motorSurgeFactor),
    );
  }

  EngineConstants copyWithMap(Map<String, double> changes) =>
      EngineConstants.fromJson({...toJson(), ...changes});
}
