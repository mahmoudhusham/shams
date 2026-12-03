import 'constants.dart';
import 'explain.dart';

/// Dust in the sky: factor = clamp(1 − slope × max(0, ΔAOD), floor, 1).
double dustSkyFactor(double deltaAod,
    [EngineConstants c = EngineConstants.defaults]) {
  final d = deltaAod > 0 ? deltaAod : 0.0;
  return (1 - c.dustSlope * d).clamp(c.dustFloor, 1.0).toDouble();
}

Explained<double> explainDustSky(double aod, double normal,
    [EngineConstants c = EngineConstants.defaults]) {
  final delta = aod - normal;
  return Explained(dustSkyFactor(delta, c), 'dustSky', [
    ExplainLine.input('aodForecast', value: aod),
    ExplainLine.input('aodNormal', value: normal),
    ExplainLine.step('deltaAod', value: delta),
    ExplainLine.constant('dustSlope', value: c.dustSlope),
    ExplainLine.constant('dustFloor', value: c.dustFloor),
  ]);
}

/// Daily storm detection from hourly `dust` (µg/m³).
bool isDustStormDay(Iterable<double?> hourlyDust,
    [EngineConstants c = EngineConstants.defaults]) {
  final vals = hourlyDust.whereType<double>();
  if (vals.isEmpty) return false;
  return vals.reduce((a, b) => a > b ? a : b) > c.dustStormThreshold;
}
