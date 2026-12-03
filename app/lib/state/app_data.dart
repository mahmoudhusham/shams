import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:shams_engine/shams_engine.dart';

/// Bundled, offline data (assets/data, synced from /data by
/// scripts/sync_assets.py).
class AppData {
  final List<Area> areas;
  final List<Appliance> appliances;
  final Map<String, ChemistryData> chemistry;
  final AodNormals aodNormals;
  final Map<String, Climatology> climatology;
  final CorrectionPrior prior;

  const AppData({
    required this.areas,
    required this.appliances,
    required this.chemistry,
    required this.aodNormals,
    required this.climatology,
    required this.prior,
  });

  Area? area(String? id) {
    for (final a in areas) {
      if (a.id == id) return a;
    }
    return null;
  }

  Appliance? appliance(String id) {
    for (final a in appliances) {
      if (a.id == id) return a;
    }
    return null;
  }

  static Future<AppData> load(AssetBundle bundle) async {
    Future<String> s(String p) => bundle.loadString('assets/data/$p');
    final areas = Area.fromCsv(await s('areas.csv'));
    final index = (await s('climatology/index.txt'))
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty);
    final clim = <String, Climatology>{};
    for (final id in index) {
      clim[id] = Climatology.fromJson(
          jsonDecode(await s('climatology/$id.json')) as Map<String, dynamic>);
    }
    CorrectionPrior prior = const CorrectionPrior();
    try {
      prior = CorrectionPrior.fromJson(
          jsonDecode(await s('correction_prior.json')) as Map<String, dynamic>);
    } catch (_) {/* optional asset */}
    return AppData(
      areas: areas,
      appliances: Appliance.fromCsv(await s('appliances.csv')),
      chemistry: ChemistryData.fromCsv(await s('chemistry.csv')),
      aodNormals: AodNormals.fromCsv(await s('aod_normal.csv')),
      climatology: clim,
      prior: prior,
    );
  }
}
