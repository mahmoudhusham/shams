import 'package:flutter/material.dart';
import 'package:shams_engine/shams_engine.dart';

import '../l10n/s.dart';
import '../state/scope.dart';
import '../ui/pictures.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'battery_test.dart';
import 'daily_log.dart';
import 'device_editor.dart';

/// Optional, any order; each raises the accuracy meter.
class ImproveScreen extends StatelessWidget {
  const ImproveScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final app = context.app;
    final c = context.c;
    final report = app.plan?.accuracy;
    Widget routeFor(String r) => switch (r) {
          'panelLabel' => const PanelLabelScreen(),
          'batteryDetails' => const BatteryDetailsScreen(),
          'inverterLabel' => const InverterLabelScreen(),
          'grid' => const GridScreen(),
          'devices' => const DevicesScreen(),
          'batteryTest' => const BatteryTestScreen(),
          'dailyLog' => const DailyLogScreen(),
          _ => const PanelLabelScreen(),
        };
    final items = report?.items ?? const <AccuracyItem>[];
    final ordered = [...items]..sort((a, b) {
        if (a.done != b.done) return a.done ? 1 : -1;
        return b.weight.compareTo(a.weight);
      });
    return Scaffold(
      appBar: AppBar(title: Text(s.t('tools.improve'))),
      body: Body(children: [
        if (report != null) ...[
          Text(s.t('acc.short', {'pct': report.percent}), style: context.tt.headlineSmall),
          const SizedBox(height: Sp.s),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(value: report.percent / 100, minHeight: 10),
          ),
          const SizedBox(height: Sp.s),
          Text(s.t('improve.sub'), style: context.tt.bodyMedium?.copyWith(color: c.textMuted)),
        ],
        const SizedBox(height: Sp.l),
        for (final i in ordered)
          if (i.route != 'home' && i.route != 'quickstart')
            Padding(
              padding: const EdgeInsets.only(bottom: Sp.s),
              child: Card(
                child: ListTile(
                  leading: Icon(i.done ? Icons.check_circle_rounded : Icons.add_circle_outline_rounded,
                      color: i.done ? c.good : c.sun),
                  title: Text(s.t(i.key)),
                  subtitle: Text(i.done ? s.t('improve.done') : s.t('improve.gain', {'n': i.weight})),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => routeFor(i.route))),
                ),
              ),
            ),
        Card(
          child: ListTile(
            leading: Icon(Icons.kitchen_rounded, color: c.sun),
            title: Text(s.t('fridge.title')),
            subtitle: Text(s.t('optional')),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const FridgeLabelScreen())),
          ),
        ),
      ]),
    );
  }
}

/// Scan a label with on-device OCR, show every value for confirmation.
/// Returns only the values the user ticked. Never saved automatically.
Future<Map<String, double>> scanAndConfirm(BuildContext context, List<String> keys) async {
  final s = S.of(context);
  final app = context.appRead;
  final text = await app.services.scanner.scan();
  if (text == null || !context.mounted) return {};
  final parsed = parseLabel(text);
  final found = {for (final k in keys) if (parsed[k] != null) k: parsed[k]!};
  if (found.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.t('ocr.none'))));
    return {};
  }
  final ticked = {...found.keys};
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: Text(s.t('ocr.confirm')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(s.t('ocr.confirmSub')),
          for (final e in found.entries)
            CheckboxListTile(
              value: ticked.contains(e.key),
              onChanged: (v) => set(() => v == true ? ticked.add(e.key) : ticked.remove(e.key)),
              title: Text(s.t('ocr.${e.key}')),
              subtitle: Text(s.nn(e.value), textDirection: TextDirection.ltr),
            ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(s.t('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(s.t('ocr.use'))),
        ],
      ),
    ),
  );
  if (ok != true) return {};
  return {for (final k in ticked) k: found[k]!};
}

Widget scanButton(BuildContext context, VoidCallback onTap) {
  final s = S.of(context);
  return OutlinedButton.icon(
    onPressed: onTap,
    icon: const Icon(Icons.photo_camera_rounded),
    label: Text(s.t('ocr.scan')),
  );
}

// ------------------------------------------------------------ panel label

class PanelLabelScreen extends StatefulWidget {
  const PanelLabelScreen({super.key});
  @override
  State<PanelLabelScreen> createState() => _PanelLabelScreenState();
}

class _PanelLabelScreenState extends State<PanelLabelScreen> {
  late PanelGroup g;
  int _rev = 0;

  @override
  void initState() {
    super.initState();
    final p = context.appRead.profile!;
    g = p.panels.isEmpty ? const PanelGroup(count: 1) : p.panels.first;
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    return Scaffold(
      appBar: AppBar(title: Text(s.t('panel.title'))),
      body: Body(key: ValueKey(_rev), children: [
        Text(s.t('panel.sub'), style: context.tt.bodyMedium?.copyWith(color: c.textMuted)),
        const SizedBox(height: Sp.m),
        scanButton(context, () async {
          final v = await scanAndConfirm(context, ['pmaxW', 'vocV', 'pmaxTempCoeffPct', 'vocTempCoeffPct']);
          if (v.isEmpty) return;
          setState(() {
            g = g.copyWith(
              pmaxW: v['pmaxW'],
              vocV: v['vocV'],
              pmaxTempCoeff: v['pmaxTempCoeffPct'] == null ? null : v['pmaxTempCoeffPct']! / 100,
              vocTempCoeff: v['vocTempCoeffPct'] == null ? null : v['vocTempCoeffPct']! / 100,
            );
            _rev++;
          });
        }),
        const SizedBox(height: Sp.l),
        SaneNumberField(
          field: 'panelW',
          label: s.t('panel.pmax'),
          unit: 'W',
          initial: g.pmaxW,
          onChanged: (v) => g = g.copyWith(pmaxW: v),
          onUnknown: () => g = g.copyWith(clearPmax: true),
        ),
        const SizedBox(height: Sp.l),
        SaneNumberField(
          field: 'panelVoc',
          label: s.t('panel.voc'),
          unit: 'V',
          initial: g.vocV,
          helper: s.t('panel.vocHelper'),
          onChanged: (v) => g = g.copyWith(vocV: v),
          onUnknown: () {},
        ),
        const SizedBox(height: Sp.l),
        SaneNumberField(
          field: 'tempCoeff',
          label: s.t('panel.tempCoeff'),
          unit: '%/°C',
          initial: g.pmaxTempCoeff == null ? null : g.pmaxTempCoeff! * 100,
          helper: s.t('panel.tempCoeffHelper'),
          onChanged: (v) => g = g.copyWith(pmaxTempCoeff: v == null ? null : -v.abs() / 100),
          onUnknown: () {},
        ),
        SectionTitle(s.t('panel.strings'), sub: s.t('panel.stringsSub')),
        Center(child: Pic((c) => StringPainter(g.panelsInSeries ?? 3, c), w: 220, h: 64)),
        const SizedBox(height: Sp.s),
        Center(
          child: CountStepper(
            value: g.panelsInSeries ?? 1,
            min: 1,
            max: 30,
            label: s.t('panel.strings'),
            onChanged: (v) => setState(() => g = g.copyWith(panelsInSeries: v)),
          ),
        ),
        Center(
          child: TextButton(
            onPressed: () => setState(() => g = g.copyWith(clearSeries: true)),
            child: Text(g.panelsInSeries == null ? s.t('panel.stringsUnknown') : s.t('dontKnow')),
          ),
        ),
        SectionTitle(s.t('panel.age')),
        ChoiceChips<double>(
          values: const [0, 1, 2, 3, 5, 8],
          selected: g.ageYears,
          label: (v) => v == 0 ? s.t('panel.new') : s.t('years', {'n': s.n(v)}),
          unknownSelected: g.ageYears == null,
          onSelected: (v) => setState(() => g = PanelGroup(
                count: g.count,
                pmaxW: g.pmaxW,
                facing: g.facing,
                shade: g.shade,
                ageYears: v,
                vocV: g.vocV,
                pmaxTempCoeff: g.pmaxTempCoeff,
                vocTempCoeff: g.vocTempCoeff,
                panelsInSeries: g.panelsInSeries,
              )),
        ),
        SectionTitle(s.t('qs.howManyPanels')),
        Center(
          child: CountStepper(
            value: g.count,
            label: s.t('qs.howManyPanels'),
            onChanged: (v) => setState(() => g = g.copyWith(count: v)),
          ),
        ),
        SectionTitle(s.t('qs.facing')),
        ChoiceChips<Facing>(
          values: const [Facing.south, Facing.flat, Facing.east, Facing.west],
          selected: g.facing == Facing.unknown ? null : g.facing,
          unknownSelected: g.facing == Facing.unknown,
          label: (f) => s.t('facing.${f.name}'),
          onSelected: (f) => setState(() => g = g.copyWith(facing: f ?? Facing.unknown)),
        ),
        SectionTitle(s.t('qs.shade')),
        ChoiceChips<Shade>(
          values: const [Shade.none, Shade.some, Shade.lots],
          selected: g.shade == Shade.unknown ? null : g.shade,
          unknownSelected: g.shade == Shade.unknown,
          label: (v) => s.t('shade.${v.name}'),
          onSelected: (v) => setState(() => g = g.copyWith(shade: v ?? Shade.unknown)),
        ),
      ]),
      bottomNavigationBar: BottomBar(children: [
        FilledButton(
          onPressed: () async {
            final app = context.appRead;
            final facingChanged = app.profile!.panels.isEmpty || app.profile!.panels.first.facing != g.facing;
            await app.update((p) => p.copyWith(panels: [g, ...p.panels.skip(1)]));
            if (facingChanged) app.refreshForecast();
            if (context.mounted) Navigator.pop(context);
          },
          child: Text(s.t('save')),
        ),
      ]),
    );
  }
}

// ------------------------------------------------------------ battery details

class BatteryDetailsScreen extends StatefulWidget {
  const BatteryDetailsScreen({super.key});
  @override
  State<BatteryDetailsScreen> createState() => _BatteryDetailsScreenState();
}

class _BatteryDetailsScreenState extends State<BatteryDetailsScreen> {
  late BatteryBank b;
  int _rev = 0;

  @override
  void initState() {
    super.initState();
    b = context.appRead.profile!.battery;
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    final app = context.app;
    final inv = app.profile!.inverter;
    final geo = bankGeometry(b, inv.batteryV);
    final lithium = b.chemistry.isLithium;
    final unitWh = (b.unitV ?? (lithium ? 12.8 : 12)) * (b.unitAh ?? ((b.unitKWh ?? 0) * 1000 / (b.unitV ?? 12.8)));
    final consistency = (b.unitV != null && b.unitAh != null) ? labelConsistency(b.unitV!, b.unitAh!, b.labelWhPerUnit) : null;
    final weight = (b.weightKgPerUnit != null && unitWh > 0)
        ? weightPlausibility(labelWh: unitWh, weightKg: b.weightKgPerUnit!, chemistry: b.chemistry, table: app.data.chemistry)
        : null;
    final mismatch = bankMismatchCheck(
        bankV: geo.v, bankKnown: b.connection != BatteryConnection.unknown, inverterV: inv.batteryV);
    return Scaffold(
      appBar: AppBar(title: Text(s.t('battery.title'))),
      body: Body(key: ValueKey(_rev), children: [
        scanButton(context, () async {
          final v = await scanAndConfirm(context, ['batteryV', 'ah', 'kwh', 'wh']);
          if (v.isEmpty) return;
          setState(() {
            b = b.copyWith(
              unitV: v['batteryV'],
              unitAh: v['ah'],
              unitKWh: v['kwh'],
              labelWhPerUnit: v['wh'] ?? (v['kwh'] == null ? null : v['kwh']! * 1000),
            );
            _rev++;
          });
        }),
        SectionTitle(s.t('qs.batteryType')),
        ChoiceChips<Chemistry>(
          values: const [Chemistry.flooded, Chemistry.gel, Chemistry.agm, Chemistry.lifepo4],
          selected: b.chemistry == Chemistry.unknown ? null : b.chemistry,
          unknownSelected: b.chemistry == Chemistry.unknown,
          label: (v) => s.t('chem.${v.name}'),
          onSelected: (v) => setState(() => b = b.copyWith(chemistry: v ?? Chemistry.unknown)),
        ),
        const SizedBox(height: Sp.l),
        SaneNumberField(
          field: 'batteryV',
          label: s.t('battery.unitV'),
          unit: 'V',
          initial: b.unitV,
          onChanged: (v) => setState(() => b = b.copyWith(unitV: v)),
          onUnknown: () {},
        ),
        const SizedBox(height: Sp.l),
        if (!lithium)
          SaneNumberField(
            field: 'batteryAh',
            label: s.t('qs.batteryAhField'),
            unit: 'Ah',
            initial: b.unitAh,
            onChanged: (v) => setState(() => b = b.copyWith(unitAh: v)),
            onUnknown: () => setState(() => b = b.copyWith(clearSize: true)),
          )
        else
          SaneNumberField(
            field: 'batteryKWh',
            label: s.t('qs.batteryKWhField'),
            unit: 'kWh',
            initial: b.unitKWh,
            onChanged: (v) => setState(() => b = b.copyWith(unitKWh: v)),
            onUnknown: () => setState(() => b = b.copyWith(clearSize: true)),
          ),
        const SizedBox(height: Sp.l),
        SaneNumberField(
          field: 'labelWh',
          label: s.t('battery.printedWh'),
          unit: 'Wh',
          initial: b.labelWhPerUnit,
          helper: s.t('battery.printedWhHelper'),
          onChanged: (v) => setState(() => b = b.copyWith(labelWhPerUnit: v)),
          onUnknown: () {},
        ),
        SectionTitle(s.t('qs.batteryCount')),
        Center(
          child: CountStepper(
            value: b.unitCount,
            max: 32,
            label: s.t('qs.batteryCount'),
            onChanged: (v) => setState(() => b = b.copyWith(unitCount: v)),
          ),
        ),
        SectionTitle(s.t('battery.connection'), sub: s.t('battery.connectionSub')),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: Sp.s,
          crossAxisSpacing: Sp.s,
          childAspectRatio: 1.4,
          children: [
            for (final cn in BatteryConnection.values)
              PictureCard(
                picture: Pic((c) => ConnectionPainter(cn, c)),
                label: cn == BatteryConnection.unknown ? s.t('dontKnow') : s.t('conn.${cn.name}'),
                selected: b.connection == cn,
                onTap: () => setState(() => b = b.copyWith(connection: cn)),
              ),
          ],
        ),
        if (b.connection == BatteryConnection.both) ...[
          const SizedBox(height: Sp.m),
          Text(s.t('battery.perString'), style: context.tt.labelLarge),
          Center(
            child: CountStepper(
              value: b.seriesPerString ?? 2,
              max: b.unitCount,
              label: s.t('battery.perString'),
              onChanged: (v) => setState(() => b = b.copyWith(seriesPerString: v)),
            ),
          ),
        ],
        const SizedBox(height: Sp.m),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(Sp.l),
            child: Text(
              s.t('battery.bank', {'v': s.nn(geo.v), 'ah': s.n(geo.ah), 'wh': s.n(geo.v * geo.ah)}),
              style: context.tt.titleMedium,
            ),
          ),
        ),
        const SizedBox(height: Sp.s),
        if (mismatch.status == CheckStatus.stop)
          WarningTile(
            status: CheckStatus.stop,
            title: s.t('safety.bankMismatch'),
            body: '${s.t('safety.bankMismatch.stop', {'v': s.nn(geo.v)})} ${s.t('askTech')}',
          ),
        if (consistency != null && !consistency.value)
          WarningTile(
            status: CheckStatus.warning,
            title: s.t('battery.labelMismatch'),
            body: s.t('battery.labelMismatchBody'),
            onHow: () => showHow(context, s.t('battery.labelMismatch'), consistency),
          ),
        SectionTitle(s.t('qs.weight')),
        SaneNumberField(
          field: 'batteryWeight',
          label: s.t('qs.weight'),
          unit: 'kg',
          initial: b.weightKgPerUnit,
          onChanged: (v) => setState(() => b = b.copyWith(weightKgPerUnit: v)),
          onUnknown: () {},
        ),
        if (weight != null) ...[
          const SizedBox(height: Sp.s),
          WarningTile(
            status: weight.verdict == WeightVerdict.tooLight ? CheckStatus.warning : CheckStatus.ok,
            title: s.t(weight.verdict == WeightVerdict.tooLight ? 'weight.tooLight' : 'weight.ok'),
            body: s.t(weight.verdict == WeightVerdict.tooLight ? 'weight.tooLightBody' : 'weight.okBody',
                {'whkg': s.n(weight.whPerKg, 1)}),
            onHow: () => showHow(context, s.t('weight.title'), weight.detail),
          ),
        ],
        SectionTitle(s.t('qs.installed')),
        Row(children: [
          Expanded(
            child: DropdownButtonFormField<int?>(
              initialValue: b.installDate?.month,
              decoration: InputDecoration(labelText: s.t('month')),
              items: [
                DropdownMenuItem(value: null, child: Text(s.t('dontKnow'))),
                for (var m = 1; m <= 12; m++) DropdownMenuItem(value: m, child: Text(s.t('month.$m'))),
              ],
              onChanged: (m) => setState(() => b = b.copyWith(
                  installDate: DateTime(b.installDate?.year ?? app.now().year, m ?? 6, 1))),
            ),
          ),
          const SizedBox(width: Sp.s),
          Expanded(
            child: DropdownButtonFormField<int?>(
              initialValue: b.installDate?.year,
              decoration: InputDecoration(labelText: s.t('year')),
              items: [
                DropdownMenuItem(value: null, child: Text(s.t('dontKnow'))),
                for (var y = app.now().year; y >= app.now().year - 15; y--)
                  DropdownMenuItem(value: y, child: Text('$y')),
              ],
              onChanged: (y) => setState(() {
                if (y == null) {
                  b = BatteryBank.fromJson({...b.toJson(), 'installDate': null});
                } else {
                  b = b.copyWith(installDate: DateTime(y, b.installDate?.month ?? 6, 1));
                }
              }),
            ),
          ),
        ]),
        SectionTitle(s.t('qs.where'), sub: s.t('qs.whereSub')),
        ChoiceChips<BatteryLocation>(
          values: const [BatteryLocation.coolRoom, BatteryLocation.hotRoom, BatteryLocation.roofOrShed],
          selected: b.locationAnswered && b.location != BatteryLocation.notSure ? b.location : null,
          unknownSelected: b.locationAnswered && b.location == BatteryLocation.notSure,
          label: (l) => s.t('loc.${l.name}'),
          onSelected: (l) => setState(() => b = b.copyWith(location: l ?? BatteryLocation.notSure, locationAnswered: true)),
        ),
        const SizedBox(height: Sp.l),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: b.mixedOldNew,
          title: Text(s.t('battery.mixed')),
          subtitle: Text(s.t('battery.mixedSub'), style: TextStyle(color: c.textMuted)),
          onChanged: (v) => setState(() => b = b.copyWith(mixedOldNew: v)),
        ),
        if (b.mixedOldNew)
          WarningTile(status: CheckStatus.warning, title: s.t('safety.mixedBattery'), body: '${s.t('safety.mixedBattery.warning')} ${s.t('askTech')}'),
      ]),
      bottomNavigationBar: BottomBar(children: [
        FilledButton(
          onPressed: () async {
            await context.appRead.update((p) => p.copyWith(
                battery: b, unknowns: {...p.unknowns}..removeWhere((k) => k == 'chemistry' || k == 'batterySize')));
            if (context.mounted) Navigator.pop(context);
          },
          child: Text(s.t('save')),
        ),
      ]),
    );
  }
}

// ------------------------------------------------------------ inverter label

class InverterLabelScreen extends StatefulWidget {
  const InverterLabelScreen({super.key});
  @override
  State<InverterLabelScreen> createState() => _InverterLabelScreenState();
}

class _InverterLabelScreenState extends State<InverterLabelScreen> {
  late Map<String, double?> v;
  int _rev = 0;

  static const fields = [
    ('ratedW', 'inverterW', 'W'),
    ('surgeW', 'inverterSurgeW', 'W'),
    ('batteryV', 'inverterBatteryV', 'V'),
    ('maxPvV', 'inverterMaxPvV', 'V'),
    ('maxPvW', 'inverterMaxPvW', 'W'),
    ('maxChargeA', 'inverterChargeA', 'A'),
    ('idleW', 'idleW', 'W'),
    ('acChargeA', 'acChargeA', 'A'),
  ];

  @override
  void initState() {
    super.initState();
    v = Map<String, double?>.from(context.appRead.profile!.inverter.toJson().map((k, x) => MapEntry(k, (x as num?)?.toDouble())));
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    return Scaffold(
      appBar: AppBar(title: Text(s.t('inv.title'))),
      body: Body(key: ValueKey(_rev), children: [
        Text(s.t('inv.sub'), style: context.tt.bodyMedium?.copyWith(color: c.textMuted)),
        const SizedBox(height: Sp.m),
        scanButton(context, () async {
          final r = await scanAndConfirm(context,
              ['ratedW', 'kva', 'surgeW', 'inverterBatteryV', 'maxPvV', 'maxPvW', 'maxChargeA', 'acChargeA', 'idleW']);
          if (r.isEmpty) return;
          setState(() {
            // If the label shows kVA and W, use W.
            if (r['ratedW'] != null) {
              v['ratedW'] = r['ratedW'];
            } else if (r['kva'] != null) {
              v['ratedW'] = r['kva']! * 1000 * 0.8;
            }
            for (final k in ['surgeW', 'maxPvV', 'maxPvW', 'maxChargeA', 'acChargeA', 'idleW']) {
              if (r[k] != null) v[k] = r[k];
            }
            if (r['inverterBatteryV'] != null) v['batteryV'] = r['inverterBatteryV'];
            _rev++;
          });
        }),
        const SizedBox(height: Sp.s),
        Text(s.t('inv.kvaNote'), style: context.tt.bodySmall?.copyWith(color: c.textMuted)),
        for (final (key, field, unit) in fields) ...[
          const SizedBox(height: Sp.l),
          SaneNumberField(
            field: field,
            label: s.t('inv.$key'),
            unit: unit,
            initial: v[key],
            helper: key == 'idleW' ? s.t('inv.idleHelper') : null,
            onChanged: (x) => v[key] = x,
            onUnknown: () => v[key] = null,
          ),
        ],
      ]),
      bottomNavigationBar: BottomBar(children: [
        FilledButton(
          onPressed: () async {
            await context.appRead.update((p) => p.copyWith(inverter: Inverter.fromJson(v)));
            if (context.mounted) Navigator.pop(context);
          },
          child: Text(s.t('save')),
        ),
      ]),
    );
  }
}

// ------------------------------------------------------------ grid

class GridScreen extends StatefulWidget {
  const GridScreen({super.key});
  @override
  State<GridScreen> createState() => _GridScreenState();
}

class _GridScreenState extends State<GridScreen> {
  late GridSupply g;
  @override
  void initState() {
    super.initState();
    g = context.appRead.profile!.grid;
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    final hours = {...?g.hours};
    return Scaffold(
      appBar: AppBar(title: Text(s.t('grid.title'))),
      body: Body(children: [
        SectionTitle(s.t('grid.how')),
        ChoiceChips<GridAvailability>(
          values: const [GridAvailability.never, GridAvailability.fewHours, GridAvailability.mostOfDay],
          selected: g.availability == GridAvailability.unknown ? null : g.availability,
          unknownSelected: g.availability == GridAvailability.unknown,
          label: (v) => s.t('grid.${v.name}'),
          onSelected: (v) => setState(() =>
              g = GridSupply(availability: v ?? GridAvailability.unknown, hours: g.hours, chargesBattery: g.chargesBattery)),
        ),
        if (g.availability == GridAvailability.fewHours || g.availability == GridAvailability.mostOfDay) ...[
          SectionTitle(s.t('grid.hours'), sub: s.t('grid.hoursSub')),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (var h = 0; h < 24; h++)
              FilterChip(
                label: Text('${h.toString().padLeft(2, '0')}:00', textDirection: TextDirection.ltr),
                selected: hours.contains(h),
                onSelected: (on) => setState(() {
                  on ? hours.add(h) : hours.remove(h);
                  g = GridSupply(availability: g.availability, hours: hours.toList()..sort(), chargesBattery: g.chargesBattery);
                }),
              ),
          ]),
          SectionTitle(s.t('grid.charges')),
          ChoiceChips<bool>(
            values: const [true, false],
            selected: g.chargesBattery,
            unknownSelected: g.chargesBattery == null,
            label: (v) => s.t(v ? 'yes' : 'no'),
            onSelected: (v) => setState(() => g = GridSupply(availability: g.availability, hours: g.hours, chargesBattery: v)),
          ),
          const SizedBox(height: Sp.s),
          Text(s.t('grid.note'), style: context.tt.bodySmall?.copyWith(color: c.textMuted)),
        ],
      ]),
      bottomNavigationBar: BottomBar(children: [
        FilledButton(
          onPressed: () async {
            await context.appRead.update((p) => p.copyWith(grid: g));
            if (context.mounted) Navigator.pop(context);
          },
          child: Text(s.t('save')),
        ),
      ]),
    );
  }
}

// ------------------------------------------------------------ fridge label

class FridgeLabelScreen extends StatefulWidget {
  const FridgeLabelScreen({super.key});
  @override
  State<FridgeLabelScreen> createState() => _FridgeLabelScreenState();
}

class _FridgeLabelScreenState extends State<FridgeLabelScreen> {
  final Map<String, double?> kwh = {};
  int _rev = 0;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    final app = context.app;
    final fridges = app.profile!.devices.where((d) => d.isFridge).toList();
    return Scaffold(
      appBar: AppBar(title: Text(s.t('fridge.title'))),
      body: Body(key: ValueKey(_rev), children: [
        Text(s.t('fridge.sub'), style: context.tt.bodyMedium?.copyWith(color: c.textMuted)),
        if (fridges.isEmpty)
          Padding(padding: const EdgeInsets.only(top: Sp.l), child: Text(s.t('fridge.none'))),
        for (final d in fridges) ...[
          SectionTitle(s.appliance(app.data.appliance(d.kind), d)),
          scanButton(context, () async {
            final r = await scanAndConfirm(context, ['kwhPerYear']);
            if (r['kwhPerYear'] != null) {
              setState(() {
                kwh[d.id] = r['kwhPerYear'];
                _rev++;
              });
            }
          }),
          const SizedBox(height: Sp.m),
          SaneNumberField(
            field: 'fridgeKWhYear',
            label: s.t('fridge.kwh'),
            unit: 'kWh/y',
            initial: kwh[d.id] ?? d.kwhPerYear,
            helper: s.t('fridge.helper'),
            onChanged: (v) => kwh[d.id] = v,
            onUnknown: () => kwh[d.id] = null,
          ),
        ],
      ]),
      bottomNavigationBar: BottomBar(children: [
        FilledButton(
          onPressed: () async {
            await context.appRead.update((p) => p.copyWith(devices: [
                  for (final d in p.devices)
                    kwh.containsKey(d.id)
                        ? Device.fromJson({...d.toJson(), 'kwhPerYear': kwh[d.id]})
                        : d
                ]));
            if (context.mounted) Navigator.pop(context);
          },
          child: Text(s.t('save')),
        ),
      ]),
    );
  }
}

// ------------------------------------------------------------ devices

class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key});
  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  late List<Device> devices;
  @override
  void initState() {
    super.initState();
    devices = [for (final d in context.appRead.profile!.devices) d.copyWith(on: true, clearWhatIf: true)];
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final month = context.appRead.now().month;
    final total = devices.fold(0.0, (t, d) => t + d.dailyWh(month));
    return Scaffold(
      appBar: AppBar(title: Text(s.t('tools.devices'))),
      body: Body(children: [
        Text(s.t('devices.total', {'wh': s.n(total)}), style: context.tt.titleMedium),
        const SizedBox(height: Sp.m),
        DeviceListEditor(devices: devices, onChanged: (d) => setState(() => devices = d)),
      ]),
      bottomNavigationBar: BottomBar(children: [
        FilledButton(
          onPressed: () async {
            await context.appRead.update((p) => p.copyWith(devices: devices));
            if (context.mounted) Navigator.pop(context);
          },
          child: Text(s.t('save')),
        ),
      ]),
    );
  }
}
