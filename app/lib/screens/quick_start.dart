import 'package:flutter/material.dart';
import 'package:shams_engine/shams_engine.dart';

import '../l10n/s.dart';
import '../state/scope.dart';
import '../ui/pictures.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'device_editor.dart';
import 'home.dart';

const kPanelChips = [300.0, 400.0, 450.0, 550.0, 600.0];
const kLeadAhChips = [100.0, 150.0, 200.0, 220.0];
const kLithiumKWhChips = [1.2, 2.4, 2.5, 5.0, 10.0];

/// Map a compass heading (direction the panel slopes down toward) to a
/// facing. North-facing is unusual in Sudan → null (choose manually).
Facing? facingFromHeading(double h) {
  final d = h % 360;
  if (d >= 135 && d < 225) return Facing.south;
  if (d >= 45 && d < 135) return Facing.east;
  if (d >= 225 && d < 315) return Facing.west;
  return null;
}

/// First launch: Area → Panels → Battery → Devices, then Home with an
/// "estimate" badge. Works offline. Every field can be skipped.
class QuickStartScreen extends StatefulWidget {
  /// When adding another system (e.g. "Shop").
  final String? profileName;
  const QuickStartScreen({super.key, this.profileName});

  @override
  State<QuickStartScreen> createState() => _QuickStartScreenState();
}

class _QuickStartScreenState extends State<QuickStartScreen> {
  int step = 0;

  // Area
  String? areaId;
  String query = '';

  // Panels
  int panelCount = 2;
  double? panelW;
  bool panelUnknown = false;
  bool panelOther = false;
  Facing facing = Facing.unknown;
  Shade shade = Shade.unknown;
  String? compassMsg;

  // Battery
  Chemistry? chem;
  bool chemPicked = false;
  double? size; // Ah or kWh
  bool sizeUnknown = false;
  bool sizeOther = false;
  int batteryCount = 1;
  bool moreBattery = false;
  double? weightKg;
  int? installYear, installMonth;
  BatteryLocation? location;

  // Devices
  String? template;
  List<Device> devices = [];

  final Set<String> unknowns = {};

  void next() => setState(() => step++);
  void back() => step == 0 ? Navigator.maybePop(context) : setState(() => step--);

  Future<void> finish() async {
    final app = context.appRead;
    final lithium = chem == Chemistry.lifepo4;
    final installDate = installYear == null ? null : DateTime(installYear!, installMonth ?? 6, 1);
    final p = SystemProfile(
      id: app.newProfileId(),
      name: widget.profileName ?? S.of(context).t('profile.home'),
      areaId: areaId ?? app.data.areas.first.id,
      panels: [
        PanelGroup(count: panelCount, pmaxW: panelUnknown ? null : panelW, facing: facing, shade: shade),
      ],
      battery: BatteryBank(
        chemistry: chem ?? Chemistry.unknown,
        unitV: lithium ? null : 12,
        unitAh: lithium || sizeUnknown ? null : size,
        unitKWh: lithium && !sizeUnknown ? size : null,
        unitCount: batteryCount,
        weightKgPerUnit: weightKg,
        installDate: installDate,
        location: location ?? BatteryLocation.notSure,
        locationAnswered: location != null,
      ),
      devices: devices,
      unknowns: {
        ...unknowns,
        if (areaId == null) 'area',
      },
    );
    await app.saveProfile(p);
    if (!mounted) return;
    app.refreshForecast();
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const HomeScreen()), (_) => false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    final titles = [s.t('qs.area'), s.t('qs.panels'), s.t('qs.battery'), s.t('qs.devices')];
    final body = switch (step) {
      0 => _area(context),
      1 => _panels(context),
      2 => _battery(context),
      _ => _devices(context),
    };
    return Scaffold(
      appBar: AppBar(
        leading: step == 0 && !Navigator.of(context).canPop()
            ? null
            : IconButton(
                tooltip: s.t('back'),
                icon: const BackButtonIcon(),
                onPressed: back,
              ),
        title: Text(titles[step]),
        actions: [
          if (step == 0)
            TextButton(
              onPressed: () async {
                final app = context.appRead;
                await app.updateSettings(app.settings.copyWith(lang: s.ar ? 'en' : 'ar'));
              },
              child: Text(s.ar ? 'English' : 'عربي'),
            ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(28),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Sp.l, 0, Sp.l, Sp.s),
            child: Row(children: [
              Text(s.t('qs.step', {'n': step + 1, 'of': 4}),
                  style: context.tt.bodySmall?.copyWith(color: c.textMuted)),
              const SizedBox(width: Sp.m),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(value: (step + 1) / 4, minHeight: 6),
                ),
              ),
            ]),
          ),
        ),
      ),
      body: AnimatedSwitcher(duration: Motion.base, child: KeyedSubtree(key: ValueKey(step), child: body)),
      bottomNavigationBar: step == 0
          ? null
          : BottomBar(children: [
              if (step < 3)
                FilledButton(onPressed: next, child: Text(s.t('next')))
              else
                FilledButton(onPressed: finish, child: Text(s.t('qs.seePlan'))),
            ]),
    );
  }

  // ------------------------------------------------------------ step 1
  Widget _area(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    final areas = context.appRead.data.areas.where((a) => a.matches(query)).toList();
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(Sp.l, Sp.s, Sp.l, Sp.s),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(s.t('qs.welcome'), style: context.tt.headlineSmall),
          const SizedBox(height: Sp.xs),
          Text(s.t('qs.areaSub'), style: context.tt.bodyMedium?.copyWith(color: c.textMuted)),
          const SizedBox(height: Sp.m),
          TextField(
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search_rounded),
              labelText: s.t('qs.searchArea'),
            ),
            onChanged: (v) => setState(() => query = v),
          ),
        ]),
      ),
      Expanded(
        child: ListView.separated(
          padding: const EdgeInsets.only(bottom: Sp.xxxl),
          itemCount: areas.length,
          separatorBuilder: (_, __) => const Divider(indent: Sp.l, endIndent: Sp.l),
          itemBuilder: (ctx, i) {
            final a = areas[i];
            return ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: Sp.l),
              leading: Icon(Icons.place_rounded, color: c.sun),
              title: Text(s.areaName(a)),
              subtitle: Text(s.stateName(a)),
              selected: a.id == areaId,
              onTap: () => setState(() {
                areaId = a.id;
                step = 1;
              }),
            );
          },
        ),
      ),
    ]);
  }

  // ------------------------------------------------------------ step 2
  Widget _panels(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    return Body(children: [
      SectionTitle(s.t('qs.howManyPanels')),
      Center(
        child: CountStepper(
          value: panelCount,
          min: 1,
          max: 60,
          label: s.t('qs.howManyPanels'),
          onChanged: (v) => setState(() => panelCount = v),
        ),
      ),
      SectionTitle(s.t('qs.panelSize'), sub: s.t('qs.panelSizeSub')),
      Wrap(spacing: Sp.s, runSpacing: Sp.s, children: [
        for (final w in kPanelChips)
          ChoiceChip(
            label: Text('${s.n(w)} W', textDirection: TextDirection.ltr),
            selected: !panelOther && !panelUnknown && panelW == w,
            onSelected: (_) => setState(() {
              panelW = w;
              panelOther = false;
              panelUnknown = false;
              unknowns.remove('panelW');
            }),
          ),
        ChoiceChip(
          label: Text(s.t('other')),
          selected: panelOther,
          onSelected: (_) => setState(() {
            panelOther = true;
            panelUnknown = false;
          }),
        ),
        ChoiceChip(
          label: Text(s.t('dontKnow')),
          selected: panelUnknown,
          onSelected: (_) => setState(() {
            panelUnknown = true;
            panelOther = false;
            panelW = null;
            unknowns.add('panelW');
          }),
        ),
      ]),
      if (panelOther)
        Padding(
          padding: const EdgeInsets.only(top: Sp.m),
          child: SaneNumberField(
            field: 'panelW',
            label: s.t('qs.panelWatts'),
            unit: 'W',
            onChanged: (v) => setState(() => panelW = v),
          ),
        ),
      SectionTitle(s.t('qs.facing'), sub: s.t('qs.facingSub')),
      OutlinedButton.icon(
        onPressed: () async {
          final h = await context.appRead.services.compass.heading();
          if (!mounted) return;
          setState(() {
            if (h == null) {
              compassMsg = s.t('qs.compassNone');
            } else {
              final f = facingFromHeading(h);
              if (f == null) {
                compassMsg = s.t('qs.compassNorth');
              } else {
                facing = f;
                compassMsg = s.t('qs.compassGot', {'f': s.t('facing.${f.name}')});
              }
            }
          });
        },
        icon: const Icon(Icons.explore_rounded),
        label: Text(s.t('qs.compassTap')),
      ),
      if (compassMsg != null)
        Padding(
          padding: const EdgeInsets.only(top: Sp.s),
          child: Text(compassMsg!, style: context.tt.bodyMedium?.copyWith(color: c.textMuted)),
        ),
      const SizedBox(height: Sp.m),
      GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: Sp.s,
        crossAxisSpacing: Sp.s,
        childAspectRatio: 1.35,
        children: [
          for (final f in [Facing.south, Facing.flat, Facing.east, Facing.west, Facing.unknown])
            PictureCard(
              picture: Pic((c) => FacingPainter(f, c)),
              label: f == Facing.unknown ? s.t('dontKnow') : s.t('facing.${f.name}'),
              selected: facing == f,
              onTap: () => setState(() => facing = f),
            ),
        ],
      ),
      SectionTitle(s.t('qs.shade')),
      ChoiceChips<Shade>(
        values: const [Shade.none, Shade.some, Shade.lots],
        selected: shade == Shade.unknown ? null : shade,
        unknownSelected: shade == Shade.unknown,
        label: (v) => s.t('shade.${v.name}'),
        onSelected: (v) => setState(() => shade = v ?? Shade.unknown),
      ),
    ]);
  }

  // ------------------------------------------------------------ step 3
  Widget _battery(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    final lithium = chem == Chemistry.lifepo4;
    final chips = lithium ? kLithiumKWhChips : kLeadAhChips;
    final unit = lithium ? 'kWh' : 'Ah';
    final now = context.appRead.now();
    return Body(children: [
      SectionTitle(s.t('qs.batteryType')),
      GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: Sp.s,
        crossAxisSpacing: Sp.s,
        childAspectRatio: 1.05,
        children: [
          for (final ch in [Chemistry.flooded, Chemistry.gel, Chemistry.lifepo4, Chemistry.unknown])
            PictureCard(
              picture: Pic((c) => BatteryPainter(ch, c)),
              label: s.t('chem.${ch.name}'),
              caption: s.t('chem.${ch.name}.hint'),
              selected: chemPicked && chem == ch,
              onTap: () => setState(() {
                final wasLithium = chem == Chemistry.lifepo4;
                chem = ch;
                chemPicked = true;
                if (wasLithium != (ch == Chemistry.lifepo4)) size = null;
                if (ch == Chemistry.unknown) {
                  unknowns.add('chemistry');
                } else {
                  unknowns.remove('chemistry');
                }
              }),
            ),
        ],
      ),
      SectionTitle(s.t(lithium ? 'qs.batterySizeKWh' : 'qs.batterySize'), sub: s.t('qs.batterySizeSub')),
      Wrap(spacing: Sp.s, runSpacing: Sp.s, children: [
        for (final v in chips)
          ChoiceChip(
            label: Text('${s.nn(v)} $unit', textDirection: TextDirection.ltr),
            selected: !sizeOther && !sizeUnknown && size == v,
            onSelected: (_) => setState(() {
              size = v;
              sizeOther = false;
              sizeUnknown = false;
              unknowns.remove('batterySize');
            }),
          ),
        ChoiceChip(
          label: Text(s.t('other')),
          selected: sizeOther,
          onSelected: (_) => setState(() {
            sizeOther = true;
            sizeUnknown = false;
          }),
        ),
        ChoiceChip(
          label: Text(s.t('dontKnow')),
          selected: sizeUnknown,
          onSelected: (_) => setState(() {
            sizeUnknown = true;
            sizeOther = false;
            size = null;
            unknowns.add('batterySize');
          }),
        ),
      ]),
      if (sizeOther)
        Padding(
          padding: const EdgeInsets.only(top: Sp.m),
          child: SaneNumberField(
            field: lithium ? 'batteryKWh' : 'batteryAh',
            label: s.t(lithium ? 'qs.batteryKWhField' : 'qs.batteryAhField'),
            unit: unit,
            onChanged: (v) => setState(() => size = v),
          ),
        ),
      SectionTitle(s.t('qs.batteryCount')),
      Center(
        child: CountStepper(
          value: batteryCount,
          min: 1,
          max: 32,
          label: s.t('qs.batteryCount'),
          onChanged: (v) => setState(() => batteryCount = v),
        ),
      ),
      const SizedBox(height: Sp.l),
      Card(
        child: Column(children: [
          ListTile(
            title: Text(s.t('qs.moreBattery')),
            subtitle: Text(s.t('optional')),
            trailing: Icon(moreBattery ? Icons.expand_less_rounded : Icons.expand_more_rounded),
            onTap: () => setState(() => moreBattery = !moreBattery),
          ),
          AnimatedSize(
            duration: Motion.base,
            curve: Motion.curve,
            child: !moreBattery
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.fromLTRB(Sp.l, 0, Sp.l, Sp.l),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      SaneNumberField(
                        field: 'batteryWeight',
                        label: s.t('qs.weight'),
                        unit: 'kg',
                        initial: weightKg,
                        onChanged: (v) => weightKg = v,
                        onUnknown: () => weightKg = null,
                      ),
                      const SizedBox(height: Sp.l),
                      Text(s.t('qs.installed'), style: context.tt.labelLarge),
                      const SizedBox(height: Sp.s),
                      Row(children: [
                        Expanded(
                          child: DropdownButtonFormField<int?>(
                            initialValue: installMonth,
                            decoration: InputDecoration(labelText: s.t('month')),
                            items: [
                              DropdownMenuItem(value: null, child: Text(s.t('dontKnow'))),
                              for (var m = 1; m <= 12; m++)
                                DropdownMenuItem(value: m, child: Text(s.t('month.$m'))),
                            ],
                            onChanged: (v) => setState(() => installMonth = v),
                          ),
                        ),
                        const SizedBox(width: Sp.s),
                        Expanded(
                          child: DropdownButtonFormField<int?>(
                            initialValue: installYear,
                            decoration: InputDecoration(labelText: s.t('year')),
                            items: [
                              DropdownMenuItem(value: null, child: Text(s.t('dontKnow'))),
                              for (var y = now.year; y >= now.year - 15; y--)
                                DropdownMenuItem(value: y, child: Text('$y')),
                            ],
                            onChanged: (v) => setState(() => installYear = v),
                          ),
                        ),
                      ]),
                      const SizedBox(height: Sp.l),
                      Text(s.t('qs.where'), style: context.tt.labelLarge),
                      const SizedBox(height: Sp.s),
                      ChoiceChips<BatteryLocation>(
                        values: const [BatteryLocation.coolRoom, BatteryLocation.hotRoom, BatteryLocation.roofOrShed],
                        selected: location,
                        unknownSelected: location == BatteryLocation.notSure,
                        label: (l) => s.t('loc.${l.name}'),
                        onSelected: (v) => setState(() => location = v ?? BatteryLocation.notSure),
                      ),
                      const SizedBox(height: Sp.xs),
                      Text(s.t('qs.whereSub'), style: context.tt.bodySmall?.copyWith(color: c.textMuted)),
                    ]),
                  ),
          ),
        ]),
      ),
    ]);
  }

  // ------------------------------------------------------------ step 4
  Widget _devices(BuildContext context) {
    final s = S.of(context);
    final app = context.appRead;
    return Body(children: [
      SectionTitle(s.t('qs.startFrom'), sub: s.t('qs.devicesSub')),
      Row(children: [
        for (final t in ['typicalHome', 'smallHome', 'shop']) ...[
          if (t != 'typicalHome') const SizedBox(width: Sp.s),
          Expanded(
            child: PictureCard(
              picture: Icon(
                switch (t) {
                  'typicalHome' => Icons.house_rounded,
                  'smallHome' => Icons.cottage_rounded,
                  _ => Icons.storefront_rounded,
                },
                size: 44,
                color: context.c.sun,
              ),
              label: s.t('tpl.$t'),
              selected: template == t,
              onTap: () => setState(() {
                template = t;
                devices = app.templateDevices(t);
              }),
            ),
          ),
        ],
      ]),
      if (template != null) ...[
        SectionTitle(s.t('qs.yourDevices'), sub: s.t('qs.yourDevicesSub')),
        DeviceListEditor(devices: devices, onChanged: (d) => setState(() => devices = d)),
      ] else ...[
        const SizedBox(height: Sp.l),
        OutlinedButton.icon(
          onPressed: () async {
            final a = await pickAppliance(context);
            if (a != null) {
              setState(() {
                template = 'custom';
                devices = [app.deviceFromAppliance(a)];
              });
            }
          },
          icon: const Icon(Icons.add_rounded),
          label: Text(s.t('qs.ownList')),
        ),
      ],
    ]);
  }
}
