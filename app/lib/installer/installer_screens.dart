import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:image_picker/image_picker.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shams_engine/shams_engine.dart';

import '../l10n/s.dart';
import '../screens/quick_start.dart';
import '../state/scope.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'activation.dart';
import 'buy_code_screen.dart';
import 'installer_store.dart';
import 'report_view.dart';

// ------------------------------------------------------------ activation

class ActivationScreen extends StatefulWidget {
  final InstallerStore store;
  const ActivationScreen({super.key, required this.store});
  @override
  State<ActivationScreen> createState() => _ActivationScreenState();
}

class _ActivationScreenState extends State<ActivationScreen> {
  final ctrl = TextEditingController();
  String? error;
  bool busy = false;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(s.t('inst.activate'))),
      body: Body(children: [
        Text(s.t('inst.activateBody'), style: context.tt.bodyLarge),
        const SizedBox(height: Sp.l),
        TextField(
          key: const Key('activationCode'),
          controller: ctrl,
          minLines: 2,
          maxLines: 5,
          decoration: InputDecoration(labelText: s.t('inst.codeField'), errorText: error),
        ),
        const SizedBox(height: Sp.m),
        TextButton.icon(
          key: const Key('buyCode'),
          icon: const Icon(Icons.shopping_bag_rounded),
          label: Text(s.t('pay.buy')),
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => BuyCodeScreen(store: widget.store))),
        ),
      ]),
      bottomNavigationBar: BottomBar(children: [
        FilledButton(
          key: const Key('activate'),
          onPressed: busy
              ? null
              : () async {
                  setState(() => busy = true);
                  final app = context.appRead;
                  try {
                    final a = await widget.store.activate(ctrl.text);
                    await app.setInstallerMode(true);
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                        content: Text(s.t('inst.activated', {'name': a.name, 'date': s.date(a.expires)}))));
                    Navigator.of(context).popUntil((r) => r.isFirst);
                  } on ActivationError catch (e) {
                    setState(() => error = s.t('inst.bad.${e.reason}'));
                  } finally {
                    if (mounted) setState(() => busy = false);
                  }
                },
          child: Text(s.t('inst.activate')),
        ),
      ]),
    );
  }
}

// ------------------------------------------------------------ home

class InstallerHomeScreen extends StatefulWidget {
  final InstallerStore store;
  const InstallerHomeScreen({super.key, required this.store});
  @override
  State<InstallerHomeScreen> createState() => _InstallerHomeScreenState();
}

class _InstallerHomeScreenState extends State<InstallerHomeScreen> {
  @override
  void initState() {
    super.initState();
    widget.store.load();
  }

  String customerLabel(S s, Customer c, int i) =>
      (c.name?.trim().isNotEmpty ?? false) ? c.name! : s.t('inst.unnamed', {'n': i + 1});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    final store = widget.store;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final a = store.activation;
        return Scaffold(
          appBar: AppBar(
            title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.t('inst.title')),
              if (a != null)
                Text(s.t('inst.validUntil', {'name': a.name, 'date': s.date(a.expires)}),
                    style: context.tt.bodySmall),
            ]),
            actions: [
              PopupMenuButton<String>(
                onSelected: (v) async {
                  final app = context.appRead;
                  switch (v) {
                    case 'logo':
                      final img = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 512);
                      if (img != null) await store.setLogo(await img.readAsBytes());
                    case 'noLogo':
                      await store.setLogo(null);
                    case 'export':
                      await app.services.sharer.shareFile(Uint8List.fromList(utf8.encode(store.exportJson())),
                          'shams_installer_backup.json', 'application/json', s.t('inst.export'));
                    case 'import':
                      final f = await openFile(acceptedTypeGroups: const [
                        XTypeGroup(label: 'JSON', extensions: ['json'], mimeTypes: ['application/json'])
                      ]);
                      if (f == null) return;
                      final bytes = await f.readAsBytes();
                      try {
                        final n = await store.importJson(utf8.decode(bytes));
                        if (context.mounted) {
                          ScaffoldMessenger.of(context)
                              .showSnackBar(SnackBar(content: Text(s.t('inst.imported', {'n': n}))));
                        }
                      } catch (_) {}
                    case 'family':
                      await app.setInstallerMode(false);
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'logo', child: Text(s.t('inst.pickLogo'))),
                  if (store.logo != null) PopupMenuItem(value: 'noLogo', child: Text(s.t('inst.removeLogo'))),
                  PopupMenuItem(value: 'export', child: Text(s.t('inst.export'))),
                  if (store.canCreate) PopupMenuItem(value: 'import', child: Text(s.t('inst.import'))),
                  PopupMenuItem(value: 'family', child: Text(s.t('inst.backToFamily'))),
                ],
              ),
            ],
          ),
          body: Body(children: [
            if (store.expired && a != null)
              WarningTile(
                  status: CheckStatus.warning, title: s.t('inst.readOnly'), body: s.t('inst.expired', {'date': s.date(a.expires)})),
            SectionTitle(s.t('inst.customers'), sub: s.t('inst.customerOnPhone')),
            if (store.customers.isEmpty) Text(s.t('inst.noCustomers'), style: TextStyle(color: c.textMuted)),
            for (final (i, cu) in store.customers.indexed)
              Card(
                child: ListTile(
                  title: Text(customerLabel(s, cu, i)),
                  subtitle: Text([
                    if (cu.phone?.isNotEmpty ?? false) cu.phone!,
                    '${cu.reports.length} · ${s.date(cu.createdAt)}',
                  ].join(' · ')),
                  onTap: () => Navigator.push(context,
                      MaterialPageRoute(builder: (_) => CustomerScreen(store: store, customerId: cu.id))),
                ),
              ),
          ]),
          floatingActionButton: store.canCreate
              ? FloatingActionButton.extended(
                  key: const Key('newCustomer'),
                  icon: const Icon(Icons.person_add_alt_rounded),
                  label: Text(s.t('inst.newCustomer')),
                  onPressed: () async {
                    final app = context.appRead;
                    final now = app.now();
                    final cu = await store.saveCustomer(Customer(
                        id: 'c${now.microsecondsSinceEpoch}',
                        createdAt: now,
                        system: SystemProfile(id: 'c${now.microsecondsSinceEpoch}', name: '-')));
                    if (!context.mounted) return;
                    await Navigator.push(context,
                        MaterialPageRoute(builder: (_) => CustomerScreen(store: store, customerId: cu.id)));
                  },
                )
              : null,
        );
      },
    );
  }
}

// ------------------------------------------------------------ customer

class CustomerScreen extends StatefulWidget {
  final InstallerStore store;
  final String customerId;
  const CustomerScreen({super.key, required this.store, required this.customerId});
  @override
  State<CustomerScreen> createState() => _CustomerScreenState();
}

class _CustomerScreenState extends State<CustomerScreen> {
  double? noonW;
  ({DateTime at, double gti, double airC})? noonWeather;
  String? noonError;

  Customer get cu => widget.store.customers.firstWhere((c) => c.id == widget.customerId);

  Future<void> _save(Customer c) => widget.store.saveCustomer(c);

  Future<void> _checkNoon() async {
    final app = context.appRead;
    final s = S.of(context);
    final p = cu.system;
    setState(() => noonError = null);
    try {
      final file = await app.services.api.areaFile(p.areaId!);
      final facing = p.panels.isEmpty ? Facing.south : p.panels.first.facing;
      final f = Forecast.fromAreaFile(file, facing == Facing.unknown ? Facing.south : facing);
      final now = app.now();
      final h = f.hourAt(now);
      if (h == null || f.age(now) > const Duration(hours: 4)) throw StateError('stale');
      setState(() => noonWeather = (at: now, gti: h.gti, airC: h.airC));
    } catch (_) {
      setState(() => noonError = s.t('check.stale'));
    }
  }

  Future<void> _report(String kind) async {
    final app = context.appRead;
    final rec = ReportRecord(kind, app.now(), cu.system,
        noonActualW: noonWeather == null ? null : noonW,
        noonAt: noonWeather?.at,
        noonGti: noonWeather?.gti,
        noonAirC: noonWeather?.airC);
    await widget.store.addReport(cu.id, rec);
    if (!mounted) return;
    await Navigator.push(
        context, MaterialPageRoute(builder: (_) => ReportScreen(store: widget.store, record: rec)));
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final store = widget.store;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final c = cu;
        final can = store.canCreate;
        final hasSystem = c.system.areaId != null;
        return Scaffold(
          appBar: AppBar(title: Text(c.name?.isNotEmpty ?? false ? c.name! : s.t('inst.newCustomer'))),
          body: Body(children: [
            TextFormField(
              initialValue: c.name,
              enabled: can,
              decoration: InputDecoration(labelText: s.t('inst.customerName')),
              onChanged: (v) => _save(c.copyWith(name: v)),
            ),
            const SizedBox(height: Sp.s),
            TextFormField(
              initialValue: c.phone,
              enabled: can,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(labelText: s.t('inst.customerPhone')),
              onChanged: (v) => _save(c.copyWith(phone: v)),
            ),
            Text(s.t('inst.customerOnPhone'), style: context.tt.bodySmall),
            SectionTitle(s.t('inst.system')),
            if (hasSystem)
              Text(systemLine(s, buildSystemReport(
                  profile: c.system,
                  climatology: context.appRead.data.climatology[c.system.areaId] ?? fallbackClimatology(15.6, 32.5),
                  now: context.appRead.now()))),
            const SizedBox(height: Sp.s),
            OutlinedButton.icon(
              key: const Key('enterSystem'),
              icon: const Icon(Icons.solar_power_rounded),
              label: Text(s.t('inst.editSystem')),
              onPressed: !can
                  ? null
                  : () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => QuickStartScreen(
                                initial: hasSystem ? c.system : null,
                                onDone: (p) => _save(cu.copyWith(system: p)),
                              ))),
            ),
            const SizedBox(height: Sp.s),
            OutlinedButton.icon(
              key: const Key('labels'),
              icon: const Icon(Icons.label_rounded),
              label: Text(s.t('inst.labels')),
              onPressed: !can || !hasSystem
                  ? null
                  : () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => LabelsScreen(system: c.system, onDone: (p) => _save(cu.copyWith(system: p))))),
            ),
            if (hasSystem && can) ...[
              SectionTitle(s.t('inst.noonDone'), sub: s.t('inst.noonSub')),
              SaneNumberField(field: 'pvW', label: s.t('inst.noonDone'), unit: 'W', onChanged: (v) => noonW = v),
              const SizedBox(height: Sp.s),
              OutlinedButton(onPressed: _checkNoon, child: Text(s.t('tools.panelCheck'))),
              if (noonError != null) Text(noonError!, style: TextStyle(color: context.c.stop)),
              if (noonWeather != null) Text(s.t('footer.updated', {'ago': s.ago(Duration.zero)})),
            ],
            if (hasSystem) ...[
              const SizedBox(height: Sp.l),
              FilledButton.tonal(
                  key: const Key('quoteReport'), onPressed: can ? () => _report('quote') : null, child: Text(s.t('inst.quote'))),
              const SizedBox(height: Sp.s),
              FilledButton(
                  key: const Key('handoverReport'),
                  onPressed: can ? () => _report('handover') : null,
                  child: Text(s.t('inst.handover'))),
              SectionTitle(s.t('inst.qr'), sub: s.t('inst.qrBody')),
              Center(
                  child: QrImageView(
                      key: const Key('systemQr'), data: encodeSystemQr(c.system), size: 220, backgroundColor: Colors.white)),
            ],
            SectionTitle(s.t('inst.reports')),
            if (c.reports.isEmpty) Text(s.t('inst.noReports')),
            for (final r in c.reports.reversed)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.description_rounded),
                title: Text(s.t(r.kind == 'quote' ? 'inst.quote' : 'inst.handover')),
                subtitle: Text(s.date(r.createdAt)),
                onTap: () => Navigator.push(
                    context, MaterialPageRoute(builder: (_) => ReportScreen(store: store, record: r))),
              ),
          ]),
        );
      },
    );
  }
}

// ------------------------------------------------------------ labels

/// The label values the safety checks need. Every field skippable.
class LabelsScreen extends StatefulWidget {
  final SystemProfile system;
  final Future<void> Function(SystemProfile) onDone;
  const LabelsScreen({super.key, required this.system, required this.onDone});
  @override
  State<LabelsScreen> createState() => _LabelsScreenState();
}

class _LabelsScreenState extends State<LabelsScreen> {
  late Map<String, dynamic> panel =
      widget.system.panels.isEmpty ? const PanelGroup(count: 1).toJson() : widget.system.panels.first.toJson();
  late Map<String, dynamic> battery = widget.system.battery.toJson();
  late Map<String, dynamic> inverter = widget.system.inverter.toJson();

  Widget field(String field, String label, Map<String, dynamic> m, String key, {String? unit}) => Padding(
        padding: const EdgeInsets.only(bottom: Sp.s),
        child: SaneNumberField(
          key: Key('label-$key'),
          field: field,
          label: label,
          unit: unit,
          initial: (m[key] as num?)?.toDouble(),
          onChanged: (v) => m[key] = key == 'panelsInSeries' ? v?.round() : v,
          onUnknown: () => m[key] = null,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final conn = BatteryConnection.values.byName(battery['connection'] as String? ?? 'unknown');
    return Scaffold(
      appBar: AppBar(title: Text(s.t('inst.labels'))),
      body: Body(children: [
        Text(s.t('inst.labelsSub')),
        SectionTitle(s.t('x.panels')),
        field('panelVoc', s.t('x.panelVoc'), panel, 'vocV', unit: 'V'),
        field('panelsInSeries', s.t('x.panelsInSeries'), panel, 'panelsInSeries'),
        SectionTitle(s.t('x.batterySize')),
        field('batteryV', s.t('x.unitV'), battery, 'unitV', unit: 'V'),
        field('labelWh', s.t('x.printedWh'), battery, 'labelWhPerUnit', unit: 'Wh'),
        ChoiceChips<BatteryConnection>(
          values: const [BatteryConnection.series, BatteryConnection.parallel, BatteryConnection.both],
          selected: conn == BatteryConnection.unknown ? null : conn,
          unknownSelected: conn == BatteryConnection.unknown,
          label: (v) => s.t('conn.${v.name}'),
          onSelected: (v) => setState(() => battery['connection'] = (v ?? BatteryConnection.unknown).name),
        ),
        SectionTitle(s.t('x.inverterRatedW')),
        field('inverterW', s.t('x.inverterRatedW'), inverter, 'ratedW', unit: 'W'),
        field('inverterSurgeW', s.t('x.inverterSurgeW'), inverter, 'surgeW', unit: 'W'),
        field('inverterBatteryV', s.t('x.inverterBatteryV'), inverter, 'batteryV', unit: 'V'),
        field('inverterMaxPvV', s.t('x.inverterMaxPvV'), inverter, 'maxPvV', unit: 'V'),
        field('inverterMaxPvW', s.t('x.inverterMaxPvW'), inverter, 'maxPvW', unit: 'W'),
        field('inverterChargeA', s.t('x.inverterMaxChargeA'), inverter, 'maxChargeA', unit: 'A'),
      ]),
      bottomNavigationBar: BottomBar(children: [
        FilledButton(
          key: const Key('saveLabels'),
          onPressed: () async {
            final p = widget.system;
            await widget.onDone(p.copyWith(
              panels: [PanelGroup.fromJson(panel), ...p.panels.skip(1)],
              battery: BatteryBank.fromJson(battery),
              inverter: Inverter.fromJson(inverter),
            ));
            if (context.mounted) Navigator.pop(context);
          },
          child: Text(s.t('save')),
        ),
      ]),
    );
  }
}

// ------------------------------------------------------------ report

class ReportScreen extends StatefulWidget {
  final InstallerStore store;
  final ReportRecord record;
  const ReportScreen({super.key, required this.store, required this.record});
  @override
  State<ReportScreen> createState() => _ReportScreenState();
}

class _ReportScreenState extends State<ReportScreen> {
  final _key = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final app = context.appRead;
    final rec = widget.record;
    final report = reportFor(app, rec);
    final name = widget.store.activation?.name ?? '';
    final qr = rec.kind == 'handover' ? encodeSystemQr(rec.system) : null;
    final text = [
      s.t(rec.kind == 'quote' ? 'inst.quote' : 'inst.handover'),
      s.t('rep.by', {'name': name}),
      systemLine(s, report),
      for (final ch in report.checks)
        () {
          final (t, b) = reportLineText(s, ch);
          return '• $t: $b';
        }(),
    ].join('\n');
    return Scaffold(
      appBar: AppBar(title: Text(s.t(rec.kind == 'quote' ? 'inst.quote' : 'inst.handover'))),
      body: Body(children: [
        RepaintBoundary(
          key: _key,
          child: ReportView(report: report, kind: rec.kind, installerName: name, logo: widget.store.logo, qr: qr),
        ),
      ]),
      bottomNavigationBar: BottomBar(children: [
        OutlinedButton.icon(
          icon: const Icon(Icons.image_rounded),
          label: Text(s.t('inst.shareImage')),
          onPressed: () async {
            final ro = _key.currentContext?.findRenderObject();
            if (ro is RenderRepaintBoundary) {
              final img = await ro.toImage(pixelRatio: 2);
              final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
              if (bytes != null) {
                await app.services.sharer.shareImage(bytes.buffer.asUint8List(), text);
                return;
              }
            }
            await app.services.sharer.shareText(text);
          },
        ),
        const SizedBox(height: Sp.s),
        FilledButton.icon(
          icon: const Icon(Icons.picture_as_pdf_rounded),
          label: Text(s.t('inst.sharePdf')),
          onPressed: () async {
            final pdf = await reportPdf(
                s: s, report: report, kind: rec.kind, installerName: name, logo: widget.store.logo, qr: qr);
            await app.services.sharer
                .shareFile(pdf, 'shams_${rec.kind}_${rec.createdAt.millisecondsSinceEpoch}.pdf', 'application/pdf', text);
          },
        ),
      ]),
    );
  }
}
