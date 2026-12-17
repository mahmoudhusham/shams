import 'package:flutter/material.dart';
import 'package:shams_engine/shams_engine.dart';

import '../l10n/s.dart';
import '../state/app_state.dart';
import '../state/scope.dart';
import '../ui/battery_chart.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'battery_test.dart';
import 'daily_log.dart';
import 'improve.dart';
import 'panel_check.dart';
import 'quick_start.dart';
import 'quote_check.dart';
import 'settings.dart';

/// Device phrase for the lead sentence: "your fridge and 2 ceiling fans".
String devicePhrase(S s, AppState app, List<Device> devices, int month) {
  if (devices.isEmpty) return s.t('lead.nothing');
  final sorted = [...devices]
    ..sort((a, b) => (b.avgWPerUnit(month) * b.activeQty).compareTo(a.avgWPerUnit(month) * a.activeQty));
  final top = sorted.take(3).map((d) {
    final name = s.appliance(app.data.appliance(d.kind), d);
    final q = d.activeQty;
    if (s.ar) return q > 1 ? '$name ($q)' : name;
    // "Ceiling fan" → "ceiling fan", but keep "TV" and "LED bulb" as written.
    final lower = name.split(' ').map((w) => w.length > 1 && w[1] == w[1].toUpperCase() && w[1] != w[1].toLowerCase() ? w : w.toLowerCase()).join(' ');
    return q > 1 ? '$q ${lower.endsWith('s') ? lower : '${lower}s'}' : lower;
  }).toList();
  final more = sorted.length > 3;
  String join(List<String> xs) {
    if (xs.length == 1) return xs.first;
    final head = xs.sublist(0, xs.length - 1).join(s.ar ? '، ' : ', ');
    // Arabic "و" attaches to the next word: "مروحة وثلاجة".
    return s.ar ? '$head و${xs.last}' : '$head ${s.t('and')} ${xs.last}';
  }

  // "fans, TV, fridge and more" — never "TV and fridge and more".
  final base = more ? top.join(s.ar ? '، ' : ', ') : join(top);
  final phrase = more ? '$base ${s.t('lead.andMore')}' : base;
  return s.ar ? phrase : 'your $phrase';
}

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final s = S.of(context);
    final c = context.c;
    final plan = app.plan;
    final p = app.profile;
    if (plan == null || p == null) return const QuickStartScreen();
    final month = app.now().month;

    final phrase = devicePhrase(s, app, plan.nightDevices, month);
    final lead = plan.runsOutAt == null
        ? s.t('lead.allNight', {'devices': phrase, 'pct': s.n(plan.night.isEmpty ? 0 : plan.night.last.socPct)})
        : s.t('lead.until', {'devices': phrase, 'time': s.time(plan.runsOutAt!)});

    return Scaffold(
      appBar: AppBar(
        title: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => _profiles(context),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.wb_sunny_rounded, color: c.sun),
              const SizedBox(width: Sp.s),
              Flexible(child: Text(p.name, overflow: TextOverflow.ellipsis)),
              const Icon(Icons.arrow_drop_down_rounded),
            ]),
          ),
        ),
        actions: [
          IconButton(
            tooltip: s.t('settings'),
            icon: const Icon(Icons.settings_rounded),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen())),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: app.refreshForecast,
        child: Body(children: [
          // ------------------------------------------------ lead
          _Lead(lead: lead, plan: plan),
          const SizedBox(height: Sp.l),
          _WhatIf(plan: plan),
          const SizedBox(height: Sp.l),
          _Accuracy(report: plan.accuracy),
          const SizedBox(height: Sp.l),
          // ------------------------------------------------ card 1
          ResultCard(
            icon: Icons.nights_stay_rounded,
            title: s.t('card.tonight'),
            big: plan.runsOutAt == null ? s.t('tonight.allNight') : s.time(plan.runsOutAt!),
            sentence: plan.runsOutAt == null
                ? s.t('tonight.sentenceOk', {'pct': s.n(plan.socAtSunsetPct)})
                : s.t('tonight.sentenceShort', {
                    'pct': s.n(plan.socAtSunsetPct),
                    'wh': s.n(plan.nightShortWh.value),
                  }),
            how: plan.runsOutDetail,
            estimate: plan.isEstimate,
            child: BatteryChart(
              points: plan.night,
              floorPct: (1 - plan.sys.dod) * 100,
              runsOutAt: plan.runsOutAt,
            ),
          ),
          const SizedBox(height: Sp.l),
          // ------------------------------------------------ card 2
          _Tomorrow(plan: plan),
          const SizedBox(height: Sp.l),
          // ------------------------------------------------ card 3
          _Health(plan: plan),
          const SizedBox(height: Sp.l),
          // ------------------------------------------------ card 4
          _Warnings(plan: plan),
          const SizedBox(height: Sp.l),
          _Tools(),
          const SizedBox(height: Sp.xl),
          _Footer(plan: plan),
        ]),
      ),
    );
  }

  void _profiles(BuildContext context) {
    final s = S.of(context);
    final app = context.appRead;
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final p in app.profiles)
            ListTile(
              leading: Icon(p.id == app.profile?.id ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded),
              title: Text(p.name),
              subtitle: Text(app.data.area(p.areaId) == null ? '' : s.areaName(app.data.area(p.areaId)!)),
              onTap: () {
                Navigator.pop(ctx);
                app.switchProfile(p.id);
              },
            ),
          ListTile(
            leading: const Icon(Icons.add_rounded),
            title: Text(s.t('profile.add')),
            onTap: () async {
              Navigator.pop(ctx);
              final name = await _askName(context);
              if (name != null && context.mounted) {
                Navigator.push(context, MaterialPageRoute(builder: (_) => QuickStartScreen(profileName: name)));
              }
            },
          ),
        ]),
      ),
    );
  }

  Future<String?> _askName(BuildContext context) {
    final s = S.of(context);
    final ctl = TextEditingController(text: s.t('profile.shop'));
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.t('profile.nameIt')),
        content: TextField(controller: ctl, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(s.t('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text.trim().isEmpty ? null : ctl.text.trim()), child: Text(s.t('next'))),
        ],
      ),
    );
  }
}

class _Lead extends StatelessWidget {
  final String lead;
  final HomePlan plan;
  const _Lead({required this.lead, required this.plan});
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    return Padding(
      padding: const EdgeInsets.only(top: Sp.s),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: plan.isEstimate
                  ? EstimateBadge(label: plan.source == WeatherSource.climatology ? s.t('estimate.noForecast') : null)
                  : const SizedBox.shrink(),
            ),
          ),
          ReadAloudButton(text: lead),
        ]),
        const SizedBox(height: Sp.xs),
        Semantics(
          header: true,
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => showHow(context, s.t('card.tonight'), plan.runsOutDetail),
            child: AnimatedSwitcher(
              duration: Motion.base,
              child: Text(lead,
                  key: ValueKey(lead),
                  style: context.tt.displaySmall?.copyWith(color: c.text)),
            ),
          ),
        ),
      ]),
    );
  }
}

/// What-if toggles: tap devices on/off, fewer fans → empty time updates.
class _WhatIf extends StatelessWidget {
  final HomePlan plan;
  const _WhatIf({required this.plan});
  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final s = S.of(context);
    final c = context.c;
    final devices = app.profile?.devices ?? const <Device>[];
    if (devices.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: Text(s.t('whatif.title'), style: context.tt.titleMedium)),
        if (app.whatIfActive) TextButton(onPressed: app.resetWhatIf, child: Text(s.t('whatif.reset'))),
      ]),
      Text(s.t('whatif.sub'), style: context.tt.bodySmall?.copyWith(color: c.textMuted)),
      const SizedBox(height: Sp.s),
      Wrap(spacing: Sp.s, runSpacing: Sp.s, children: [
        for (final d in devices)
          _WhatIfChip(d: d),
      ]),
    ]);
  }
}

class _WhatIfChip extends StatelessWidget {
  final Device d;
  const _WhatIfChip({required this.d});
  @override
  Widget build(BuildContext context) {
    final app = context.appRead;
    final s = S.of(context);
    final c = context.c;
    final a = app.data.appliance(d.kind);
    final name = s.appliance(a, d);
    final q = d.whatIfQty ?? d.qty;
    return Container(
      decoration: BoxDecoration(
        color: d.on ? c.sun.withValues(alpha: 0.14) : c.surface,
        borderRadius: BorderRadius.circular(Sp.chipRadius),
        border: Border.all(color: d.on ? c.sun : c.border, width: 1.5),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Flexible(
         child: Semantics(
          toggled: d.on,
          button: true,
          label: name,
          child: InkWell(
            borderRadius: BorderRadius.circular(Sp.chipRadius),
            onTap: () => app.setDeviceOn(d.id, !d.on),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  ExcludeSemantics(
                    child: Icon(d.on ? Icons.toggle_on_rounded : Icons.toggle_off_outlined,
                        color: d.on ? c.sun : c.textMuted),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                   child: ExcludeSemantics(
                    child: Text(d.qty > 1 ? '$name × $q' : name,
                        overflow: TextOverflow.ellipsis,
                        style: context.tt.labelLarge?.copyWith(
                            color: d.on ? c.text : c.textMuted,
                            decoration: d.on ? null : TextDecoration.lineThrough)),
                  ),
                  ),
                ]),
              ),
            ),
          ),
        ),
        ),
        if (d.on && d.qty > 1)
          IconButton(
            tooltip: s.t('whatif.fewer', {'name': name}),
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.remove_circle_outline_rounded, size: 22),
            onPressed: q > 1 ? () => app.setDeviceWhatIfQty(d.id, q - 1) : null,
          ),
        if (d.on && d.qty > 1 && q < d.qty)
          IconButton(
            tooltip: s.t('whatif.more', {'name': name}),
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.add_circle_outline_rounded, size: 22),
            onPressed: () => app.setDeviceWhatIfQty(d.id, q + 1),
          ),
      ]),
    );
  }
}

class _Accuracy extends StatelessWidget {
  final AccuracyReport report;
  const _Accuracy({required this.report});
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    final missing = report.missing;
    final first = missing.isEmpty ? null : missing.first;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(Sp.cardRadius),
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ImproveScreen())),
        child: Padding(
          padding: const EdgeInsets.all(Sp.l),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Icon(Icons.track_changes_rounded, color: c.sun),
              const SizedBox(width: Sp.s),
              Expanded(
                child: Text(
                  first == null
                      ? s.t('acc.full', {'pct': report.percent})
                      : s.t('acc.sentence', {'pct': report.percent, 'item': s.t(first.key)}),
                  style: context.tt.titleMedium,
                ),
              ),
              Icon(Directionality.of(context) == TextDirection.rtl
                  ? Icons.chevron_left_rounded
                  : Icons.chevron_right_rounded),
            ]),
            const SizedBox(height: Sp.m),
            Semantics(
              label: s.t('acc.meter'),
              value: '${report.percent}%',
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(value: report.percent / 100, minHeight: 10),
              ),
            ),
            if (missing.length > 1) ...[
              const SizedBox(height: Sp.s),
              Text(
                s.t('acc.next', {'items': missing.skip(1).take(3).map((i) => s.t(i.key)).join(s.ar ? '، ' : ', ')}),
                style: context.tt.bodySmall?.copyWith(color: c.textMuted),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

class _Tomorrow extends StatelessWidget {
  final HomePlan plan;
  const _Tomorrow({required this.plan});
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    final t = plan.tomorrow;
    String sentence;
    if (t.dustStorm) {
      sentence = s.t('sun.storm', {'pct': s.n(t.dustReductionPct)});
    } else if (!t.dustChecked) {
      sentence = s.t('sun.dustNotChecked');
    } else if (t.dustReductionPct >= 5) {
      sentence = s.t('sun.dusty', {'pct': s.n(t.dustReductionPct)});
    } else {
      sentence = s.t('sun.clear');
    }
    return ResultCard(
      icon: t.dustStorm ? Icons.storm_rounded : (t.dustReductionPct >= 5 ? Icons.blur_on_rounded : Icons.wb_sunny_rounded),
      accent: t.dustStorm ? c.warn : null,
      title: s.t('card.tomorrow'),
      big: '${s.n(t.expectedKWh, 1)} kWh',
      sentence: sentence,
      how: t.detail,
      estimate: plan.source == WeatherSource.climatology,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (t.dustStorm)
          WarningTile(status: CheckStatus.warning, title: s.t('sun.chargeToday'), body: s.t('sun.chargeTodayBody')),
        if (t.strongWind)
          WarningTile(
              status: CheckStatus.warning,
              title: s.t('sun.wind'),
              body: s.t('sun.windBody', {'g': s.n(t.maxGustKmh)})),
      ]),
    );
  }
}

class _Health extends StatelessWidget {
  final HomePlan plan;
  const _Health({required this.plan});
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final app = context.app;
    final h = plan.health;
    final p = app.profile!;
    final tested = h.fromTest;
    final due = h.retestDue || !tested;
    final months = h.monthsTo80;
    final sentence = h.health <= 0.80
        ? s.t('health.below80')
        : months.isInfinite || months > 240
            ? s.t('health.sentenceLong', {'pct': s.n(h.health * 100)})
            : s.t('health.sentence', {'pct': s.n(h.health * 100), 'm': s.months(months)});
    return ResultCard(
      icon: Icons.battery_charging_full_rounded,
      title: s.t('card.health'),
      big: '${s.n(h.health * 100)}%',
      sentence: '$sentence ${tested ? s.t('health.measured') : s.t('health.predicted')}',
      how: h.detail,
      estimate: h.detail.isEstimate,
      actions: [
        if (due)
          FilledButton.tonalIcon(
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const BatteryTestScreen())),
            icon: const Icon(Icons.timer_rounded),
            label: Text(s.t('health.testNow')),
          ),
        if (!p.battery.locationAnswered)
          TextButton(
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const BatteryDetailsScreen())),
            child: Text(s.t('health.addLocation')),
          ),
      ],
    );
  }
}

class _Warnings extends StatelessWidget {
  final HomePlan plan;
  const _Warnings({required this.plan});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final app = context.app;
    final tiles = <Widget>[];
    for (final w in plan.warnings) {
      final v = {for (final e in w.values.entries) e.key: s.nn(e.value)};
      switch (w.kind) {
        case WarningKind.panelsTooSmall:
          tiles.add(WarningTile(
              status: CheckStatus.warning,
              title: s.t('warn.panelsSmall'),
              body: s.t('warn.panelsSmallBody', v),
              onHow: () => showHow(context, s.t('warn.panelsSmall'), plan.sizing!.neededKWp)));
        case WarningKind.batteryTooSmall:
          tiles.add(WarningTile(
              status: CheckStatus.warning,
              title: s.t('warn.batterySmall'),
              body: s.t('warn.batterySmallBody', {...v, 'needAh': s.n(w.values['needAh']!), 'haveAh': s.n(w.values['haveAh']!)}),
              onHow: () => showHow(context, s.t('warn.batterySmall'), plan.sizing!.neededBankWh)));
        case WarningKind.nightShort:
          tiles.add(WarningTile(
              status: CheckStatus.warning,
              title: s.t('warn.nightShort'),
              body: s.t('warn.nightShortBody', {'wh': s.n(w.values['wh']!)}),
              onHow: () => showHow(context, s.t('warn.nightShort'), plan.nightShortWh)));
        case WarningKind.rarelyFull:
          tiles.add(WarningTile(status: CheckStatus.warning, title: s.t('warn.rarelyFull'), body: s.t('warn.rarelyFullBody')));
        case WarningKind.cleanPanels:
          tiles.add(WarningTile(
            status: CheckStatus.note,
            title: s.t('warn.clean'),
            body: s.t('warn.cleanBody', {'wh': s.n(w.values['gainWh'] ?? 0), 'pct': s.n(plan.cleanliness.value * 100)}),
            onHow: () => showHow(context, s.t('warn.clean'), const SoilingModel().explain(plan.cleanliness)),
            action: TextButton.icon(
              onPressed: () async {
                await app.markCleaned();
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.t('cleaned.done'))));
                }
              },
              icon: const Icon(Icons.cleaning_services_rounded),
              label: Text(s.t('cleaned.button')),
            ),
          ));
        case WarningKind.stormTomorrow:
          break; // shown on the tomorrow card
        case WarningKind.strongWind:
          break;
        case WarningKind.driftClean:
          tiles.add(WarningTile(status: CheckStatus.note, title: s.t('warn.drift'), body: s.t('warn.driftBody')));
        case WarningKind.batteryRetest:
          tiles.add(WarningTile(status: CheckStatus.note, title: s.t('warn.retest'), body: s.t('warn.retestBody')));
        case WarningKind.belowEndOfLife:
          tiles.add(WarningTile(status: CheckStatus.warning, title: s.t('warn.eol'), body: s.t('warn.eolBody')));
      }
    }
    for (final ch in plan.safety) {
      if (ch.status == CheckStatus.ok) continue;
      final missing = ch.missing.map((m) => s.explainLabel(m)).join(s.ar ? '، ' : ', ');
      tiles.add(WarningTile(
        status: ch.status,
        title: s.t('safety.${ch.id}'),
        body: ch.status == CheckStatus.notChecked
            ? s.t('safety.notChecked', {'missing': missing})
            : '${s.t('safety.${ch.id}.${ch.status.name}', {'v': s.n(ch.detail.value ?? 0)})} ${s.t('askTech')}',
        onHow: ch.detail.lines.isEmpty ? null : () => showHow(context, s.t('safety.${ch.id}'), ch.detail),
      ));
    }
    final passed = plan.safety.where((c) => c.status == CheckStatus.ok).length;
    return ResultCard(
      icon: Icons.shield_rounded,
      title: s.t('card.warnings'),
      sentence: tiles.isEmpty ? s.t('warn.none') : s.t('warn.count', {'n': tiles.length, 'ok': passed}),
      shareable: true,
      child: tiles.isEmpty ? null : Column(children: tiles),
      actions: [
        if (!plan.warnings.any((w) => w.kind == WarningKind.cleanPanels))
          TextButton.icon(
            onPressed: () async {
              await app.markCleaned();
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.t('cleaned.done'))));
              }
            },
            icon: const Icon(Icons.cleaning_services_rounded),
            label: Text(s.t('cleaned.button')),
          ),
      ],
    );
  }
}

class _Tools extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final s = S.of(context);
    final c = context.c;
    Widget tile(IconData i, String title, String sub, Widget Function() page) => Card(
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: Sp.l, vertical: Sp.xs),
            leading: Icon(i, color: c.sun),
            title: Text(title, style: context.tt.titleMedium),
            subtitle: Text(sub),
            trailing: Icon(Directionality.of(context) == TextDirection.rtl
                ? Icons.chevron_left_rounded
                : Icons.chevron_right_rounded),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => page())),
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionTitle(s.t('tools.title')),
      tile(Icons.tune_rounded, s.t('tools.improve'), s.t('tools.improveSub'), () => const ImproveScreen()),
      const SizedBox(height: Sp.s),
      tile(Icons.devices_other_rounded, s.t('tools.devices'), s.t('tools.devicesSub'), () => const DevicesScreen()),
      const SizedBox(height: Sp.s),
      if (!app.installerMode)
        tile(Icons.battery_unknown_rounded, s.t('tools.batteryTest'), s.t('tools.batteryTestSub'), () => const BatteryTestScreen()),
      const SizedBox(height: Sp.s),
      tile(Icons.solar_power_rounded, s.t('tools.panelCheck'), s.t('tools.panelCheckSub'), () => const PanelCheckScreen()),
      const SizedBox(height: Sp.s),
      tile(Icons.request_quote_rounded, s.t('tools.quote'), s.t('tools.quoteSub'), () => const QuoteCheckScreen()),
      const SizedBox(height: Sp.s),
      tile(Icons.edit_calendar_rounded, s.t('tools.log'), s.t('tools.logSub'), () => const DailyLogScreen()),
      if (app.installer != null) ...[
        const SizedBox(height: Sp.s),
        app.installer!.entryTile(context),
      ],
    ]);
  }
}

class _Footer extends StatelessWidget {
  final HomePlan plan;
  const _Footer({required this.plan});
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    final text = switch (plan.source) {
      WeatherSource.forecast => s.t('footer.updated', {'ago': s.ago(plan.forecastAge ?? Duration.zero)}),
      WeatherSource.cachedForecast => s.t('footer.cached', {'ago': s.ago(plan.forecastAge ?? Duration.zero)}),
      WeatherSource.climatology => s.t('footer.offline'),
    };
    return Column(children: [
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(plan.source == WeatherSource.climatology ? Icons.cloud_off_rounded : Icons.cloud_done_rounded,
            size: 16, color: c.textMuted),
        const SizedBox(width: 6),
        Flexible(
          child: Text(text, textAlign: TextAlign.center, style: context.tt.bodySmall?.copyWith(color: c.textMuted)),
        ),
      ]),
      if (plan.source != WeatherSource.climatology) ...[
        const SizedBox(height: 4),
        Text(s.t('attribution'),
            textAlign: TextAlign.center, style: context.tt.bodySmall?.copyWith(color: c.textMuted)),
      ],
      const SizedBox(height: 4),
      Text(s.t('footer.climate'),
          textAlign: TextAlign.center, style: context.tt.bodySmall?.copyWith(color: c.textMuted)),
    ]);
  }
}
