import 'package:flutter/material.dart';
import 'package:shams_engine/shams_engine.dart';

import '../l10n/s.dart';
import '../state/scope.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'improve.dart';

/// Installer's offer → recommended vs offered, safety checks. No prices.
class QuoteCheckScreen extends StatefulWidget {
  const QuoteCheckScreen({super.key});
  @override
  State<QuoteCheckScreen> createState() => _QuoteCheckScreenState();
}

class _QuoteCheckScreenState extends State<QuoteCheckScreen> {
  final Map<String, double?> v = {};
  Chemistry chem = Chemistry.unknown;
  BatteryConnection conn = BatteryConnection.unknown;
  QuoteCheck? result;
  int _rev = 0;

  static const fields = [
    ('panelCount', 'panelCount', ''),
    ('panelW', 'panelW', 'W'),
    ('panelVoc', 'panelVoc', 'V'),
    ('panelsInSeries', 'panelsInSeries', ''),
    ('batteryV', 'batteryV', 'V'),
    ('batteryAh', 'batteryAh', 'Ah'),
    ('batteryKWh', 'batteryKWh', 'kWh'),
    ('batteryCount', 'batteryCount', ''),
    ('inverterW', 'inverterW', 'W'),
    ('inverterSurgeW', 'inverterSurgeW', 'W'),
    ('inverterBatteryV', 'inverterBatteryV', 'V'),
    ('inverterMaxPvV', 'inverterMaxPvV', 'V'),
  ];

  void _run() {
    final app = context.appRead;
    final clim = app.climatology ?? fallbackClimatology(15.6, 32.5);
    final worst = clim.worstMonth;
    setState(() {
      result = checkQuote(
        Quote(
          panelCount: v['panelCount']?.round(),
          panelW: v['panelW'],
          panelVoc: v['panelVoc'],
          panelsInSeries: v['panelsInSeries']?.round(),
          chemistry: chem,
          batteryV: v['batteryV'],
          batteryAh: v['batteryAh'],
          batteryKWh: v['batteryKWh'],
          batteryCount: v['batteryCount']?.round(),
          connection: conn,
          inverterW: v['inverterW'],
          inverterSurgeW: v['inverterSurgeW'],
          inverterBatteryV: v['inverterBatteryV'],
          inverterMaxPvV: v['inverterMaxPvV'],
        ),
        app.profile!,
        worstSunHours: worst.ghiKWh,
        worstMonthTempC: worst.tMean,
        coldestMorningC: app.climatology?.coldestMorningC,
        month: app.now().month,
        c: app.settings.constants,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    return Scaffold(
      appBar: AppBar(title: Text(s.t('tools.quote'))),
      body: Body(key: ValueKey(_rev), children: [
        Text(s.t('quote.intro'), style: context.tt.bodyLarge),
        const SizedBox(height: Sp.m),
        scanButton(context, () async {
          final r = await scanAndConfirm(context, ['pmaxW', 'vocV', 'ah', 'kwh', 'batteryV', 'ratedW', 'surgeW', 'maxPvV', 'inverterBatteryV']);
          if (r.isEmpty) return;
          setState(() {
            v['panelW'] = r['pmaxW'] ?? v['panelW'];
            v['panelVoc'] = r['vocV'] ?? v['panelVoc'];
            v['batteryAh'] = r['ah'] ?? v['batteryAh'];
            v['batteryKWh'] = r['kwh'] ?? v['batteryKWh'];
            v['batteryV'] = r['batteryV'] ?? v['batteryV'];
            v['inverterW'] = r['ratedW'] ?? v['inverterW'];
            v['inverterSurgeW'] = r['surgeW'] ?? v['inverterSurgeW'];
            v['inverterMaxPvV'] = r['maxPvV'] ?? v['inverterMaxPvV'];
            v['inverterBatteryV'] = r['inverterBatteryV'] ?? v['inverterBatteryV'];
            _rev++;
          });
        }),
        const SizedBox(height: Sp.s),
        Text(s.t('quote.skipNote'), style: context.tt.bodySmall?.copyWith(color: c.textMuted)),
        SectionTitle(s.t('qs.batteryType')),
        ChoiceChips<Chemistry>(
          values: const [Chemistry.flooded, Chemistry.gel, Chemistry.agm, Chemistry.lifepo4],
          selected: chem == Chemistry.unknown ? null : chem,
          unknownSelected: chem == Chemistry.unknown,
          label: (x) => s.t('chem.${x.name}'),
          onSelected: (x) => setState(() => chem = x ?? Chemistry.unknown),
        ),
        SectionTitle(s.t('battery.connection')),
        ChoiceChips<BatteryConnection>(
          values: const [BatteryConnection.series, BatteryConnection.parallel, BatteryConnection.both],
          selected: conn == BatteryConnection.unknown ? null : conn,
          unknownSelected: conn == BatteryConnection.unknown,
          label: (x) => s.t('conn.${x.name}'),
          onSelected: (x) => setState(() => conn = x ?? BatteryConnection.unknown),
        ),
        for (final (key, field, unit) in fields) ...[
          const SizedBox(height: Sp.l),
          SaneNumberField(
            field: field,
            label: s.t('quote.$key'),
            unit: unit.isEmpty ? null : unit,
            initial: v[key],
            decimal: unit.isNotEmpty,
            onChanged: (x) => v[key] = x,
            onUnknown: () => v[key] = null,
          ),
        ],
        const SizedBox(height: Sp.l),
        FilledButton(onPressed: _run, child: Text(s.t('quote.check'))),
        if (result != null) ...[
          const SizedBox(height: Sp.l),
          ResultCard(
            icon: Icons.request_quote_rounded,
            title: s.t('quote.result'),
            sentence: s.t('quote.resultSub'),
            child: Column(children: [
              for (final l in result!.lines)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(s.t('quote.item.${l.item}')),
                  subtitle: Text(
                    s.t('quote.line', {
                      'rec': s.n(l.recommended, 1),
                      'off': l.offered == null ? s.t('dontKnow') : s.n(l.offered!, 1),
                      'u': l.unit,
                    }),
                  ),
                  trailing: Text(s.t('quote.v.${l.verdict.name}'),
                      style: context.tt.labelLarge?.copyWith(
                          color: switch (l.verdict) {
                        QuoteVerdict.enough => c.good,
                        QuoteVerdict.tooSmall => c.stop,
                        _ => c.textMuted,
                      })),
                ),
              const Divider(),
              for (final ch in result!.safety)
                WarningTile(
                  status: ch.status,
                  title: s.t('safety.${ch.id}'),
                  body: ch.status == CheckStatus.notChecked
                      ? s.t('safety.notChecked', {'missing': ch.missing.map(s.explainLabel).join(s.ar ? '، ' : ', ')})
                      : ch.status == CheckStatus.ok
                          ? s.t('safety.${ch.id}.ok')
                          : '${s.t('safety.${ch.id}.${ch.status.name}', {'v': s.n(ch.detail.value ?? 0)})} ${s.t('askTech')}',
                  onHow: ch.detail.lines.isEmpty ? null : () => showHow(context, s.t('safety.${ch.id}'), ch.detail),
                ),
            ]),
          ),
        ],
      ]),
    );
  }
}
