import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shams_engine/shams_engine.dart';

import '../l10n/s.dart';
import '../state/app_state.dart';
import '../state/scope.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'improve.dart';
import 'share_dialog.dart';

/// One-night battery test: checklist → one "start" tap → optional readings →
/// alarm / target / "about what time did it switch off?" → shareable result.
class BatteryTestScreen extends StatefulWidget {
  const BatteryTestScreen({super.key});
  @override
  State<BatteryTestScreen> createState() => _BatteryTestScreenState();
}

class _BatteryTestScreenState extends State<BatteryTestScreen> {
  final Set<int> checked = {};
  LoadSource source = LoadSource.inverter;
  double? loadW;
  bool remind = true;
  BatteryTestResult? result;
  double? _reading;
  double? _cutoffV;
  bool _cutoffNoShow = false;
  BatteryTestSession? _finished;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final app = context.app;
    final session = app.batteryTest;
    return Scaffold(
      appBar: AppBar(title: Text(s.t('test.title'))),
      body: app.installerMode
          ? Body(children: [Text(s.t('test.installerOnly'), style: context.tt.bodyLarge)])
          : result != null
          ? _result(context, result!)
          : session == null
              ? _setup(context)
              : _running(context, session),
    );
  }

  ResolvedSystem _sys(BuildContext context) {
    final app = context.appRead;
    return resolve(app.profile!, c: app.settings.constants, health: 1.0);
  }

  // ------------------------------------------------------------ setup
  Widget _setup(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    final app = context.app;
    final sys = _sys(context);
    final suggested = suggestedTestLoadW(sys.bankWh, sys.chemistry, c: app.settings.constants);
    final expected = loadW == null || loadW! <= 0
        ? null
        : expectedTestHours(sys.bankWh, sys.chemistry, loadW!, c: app.settings.constants);
    final sizeUnknown = app.profile!.battery.unitAh == null && app.profile!.battery.unitKWh == null;
    final items = [
      (Icons.battery_full_rounded, 'test.check1'),
      (Icons.nights_stay_rounded, 'test.check2'),
      (Icons.power_off_rounded, 'test.check3'),
      (Icons.kitchen_rounded, 'test.check4'),
    ];
    final ready = checked.length >= 3 && checked.containsAll([0, 1, 2]) && loadW != null && loadW! > 0;
    return Body(children: [
      Text(s.t('test.intro', {'target': s.n(testTarget(sys.chemistry) * 100)}), style: context.tt.bodyLarge),
      const SizedBox(height: Sp.m),
      WarningTile(status: CheckStatus.note, title: s.t('test.warnTitle'), body: s.t('test.warnBody')),
      if (sizeUnknown)
        WarningTile(
          status: CheckStatus.warning,
          title: s.t('test.sizeUnknown'),
          body: s.t('test.sizeUnknownBody'),
          action: TextButton(
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const BatteryDetailsScreen())),
            child: Text(s.t('tools.improve')),
          ),
        ),
      SectionTitle(s.t('test.checklist')),
      for (var i = 0; i < items.length; i++)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: checked.contains(i),
          onChanged: (v) => setState(() => v == true ? checked.add(i) : checked.remove(i)),
          secondary: Icon(items[i].$1, color: c.sun, size: 32),
          title: Text(s.t(items[i].$2)),
          subtitle: Text(s.t('${items[i].$2}.sub')),
        ),
      SectionTitle(s.t('test.load'), sub: s.t('test.loadSub', {'w': s.n(suggested)})),
      ChoiceChips<LoadSource>(
        values: LoadSource.values,
        selected: source,
        unknown: false,
        label: (v) => s.t('test.src.${v.name}'),
        onSelected: (v) => setState(() => source = v ?? source),
      ),
      if (source == LoadSource.labels)
        Padding(
          padding: const EdgeInsets.only(top: Sp.s),
          child: Text(s.t('test.lowAccuracy'), style: context.tt.bodySmall?.copyWith(color: c.warn)),
        ),
      const SizedBox(height: Sp.m),
      SaneNumberField(
        field: 'loadW',
        label: s.t('test.loadW'),
        unit: 'W',
        onChanged: (v) => setState(() => loadW = v),
      ),
      if (expected != null) ...[
        const SizedBox(height: Sp.m),
        Text(s.t('test.expected', {'d': s.duration(expected)}), style: context.tt.titleMedium),
      ],
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: remind,
        onChanged: (v) => setState(() => remind = v),
        title: Text(s.t('test.remind')),
        subtitle: Text(expected == null
            ? s.t('test.remindSub')
            : s.t('test.remindAt', {'t': s.time(app.now().add(Duration(minutes: (expected * 60).round())))})),
      ),
      const SizedBox(height: Sp.l),
      FilledButton.icon(
        onPressed: !ready
            ? null
            : () async {
                final now = app.now();
                await app.startBatteryTest(BatteryTestSession(
                  start: now,
                  labelWh: sys.bankWh,
                  chemistry: sys.chemistry,
                  readings: [LoadReading(now, loadW!)],
                  loadSource: source,
                  bankV: sys.bankV,
                  remindAt: remind && expected != null ? now.add(Duration(minutes: (expected * 60).round())) : null,
                ));
              },
        icon: const Icon(Icons.play_arrow_rounded),
        label: Text(s.t('test.start')),
      ),
      if (!ready)
        Padding(
          padding: const EdgeInsets.only(top: Sp.s),
          child: Text(s.t('test.notReady'), style: context.tt.bodySmall?.copyWith(color: c.textMuted)),
        ),
    ]);
  }

  // ------------------------------------------------------------ running
  Widget _running(BuildContext context, BatteryTestSession t) {
    final s = S.of(context);
    final c = context.c;
    final app = context.app;
    final now = app.now();
    final hours = now.difference(t.start).inSeconds / 3600;
    final delivered = deliveredBatteryWh(t.readings, now, c: app.settings.constants);
    final target = t.labelWh * testTarget(t.chemistry);
    return Body(children: [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(Sp.xl),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(s.t('test.running'), style: context.tt.titleMedium?.copyWith(color: c.textMuted)),
            const SizedBox(height: Sp.s),
            Text(s.duration(hours), style: context.tt.displaySmall),
            const SizedBox(height: Sp.s),
            Text(s.t('test.progress', {'wh': s.n(delivered), 'target': s.n(target)}), style: context.tt.bodyLarge),
            const SizedBox(height: Sp.m),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(value: (delivered / target).clamp(0, 1), minHeight: 10),
            ),
            if (t.remindAt != null) ...[
              const SizedBox(height: Sp.m),
              Text(s.t('test.remindSet', {'t': s.time(t.remindAt!)}), style: context.tt.bodyMedium),
            ],
          ]),
        ),
      ),
      SectionTitle(s.t('test.reading'), sub: s.t('test.readingSub')),
      Row(children: [
        Expanded(
          child: SaneNumberField(
            field: 'loadW',
            label: s.t('test.loadW'),
            unit: 'W',
            onChanged: (v) => _reading = v,
          ),
        ),
        const SizedBox(width: Sp.s),
        OutlinedButton(
          onPressed: () {
            if (_reading != null && _reading! > 0) app.addTestReading(_reading!);
          },
          child: Text(s.t('add')),
        ),
      ]),
      Text(s.t('test.readings', {'n': t.readings.length}), style: context.tt.bodySmall?.copyWith(color: c.textMuted)),
      SectionTitle(s.t('test.howEnded')),
      FilledButton.icon(
        onPressed: () => _finish(context, t, now, alarmed: true),
        icon: const Icon(Icons.notifications_active_rounded),
        label: Text(s.t('test.alarmNow')),
      ),
      const SizedBox(height: Sp.s),
      OutlinedButton.icon(
        onPressed: () => _finish(context, t, now, alarmed: false),
        icon: const Icon(Icons.flag_rounded),
        label: Text(s.t('test.targetReached')),
      ),
      const SizedBox(height: Sp.s),
      OutlinedButton.icon(
        onPressed: () async {
          final picked = await showTimePicker(
            context: context,
            initialTime: TimeOfDay.fromDateTime(now),
            helpText: s.t('test.whenOff'),
          );
          if (picked == null || !context.mounted) return;
          var at = DateTime(t.start.year, t.start.month, t.start.day, picked.hour, picked.minute);
          if (at.isBefore(t.start)) at = at.add(const Duration(days: 1));
          if (at.isAfter(now)) at = now;
          _finish(context, t, at, alarmed: true);
        },
        icon: const Icon(Icons.bedtime_rounded),
        label: Text(s.t('test.fellAsleep')),
      ),
      Text(s.t('test.eventLog'), style: context.tt.bodySmall?.copyWith(color: c.textMuted)),
      const SizedBox(height: Sp.s),
      TextButton(
        onPressed: () => _finish(context, t, now, alarmed: false, inconclusive: true),
        child: Text(s.t('test.dontKnowWhen')),
      ),
      const SizedBox(height: Sp.l),
      TextButton(onPressed: app.cancelBatteryTest, child: Text(s.t('test.cancel'))),
    ]);
  }

  void _finish(BuildContext context, BatteryTestSession t, DateTime end,
      {required bool alarmed, bool inconclusive = false}) {
    final app = context.appRead;
    final delivered = deliveredBatteryWh(t.readings, end, c: app.settings.constants);
    final hours = end.difference(t.start).inSeconds / 3600;
    setState(() {
      _finished = t;
      result = evaluateBatteryTest(
        labelWh: t.labelWh,
        chemistry: t.chemistry,
        deliveredWh: delivered,
        hours: hours,
        alarmed: alarmed,
        lowAccuracyLoad: t.lowAccuracy,
        inconclusive: inconclusive,
        c: app.settings.constants,
      );
    });
  }

  // ------------------------------------------------------------ result
  Widget _result(BuildContext context, BatteryTestResult r) {
    final s = S.of(context);
    final c = context.c;
    final app = context.app;
    final outcomeKey = 'test.out.${r.outcome.name}';
    final t = _finished ?? app.batteryTest;
    final timing = testTiming(app.profile!, t?.start ?? app.now(), table: app.data.chemistry);
    final cutoff = cutoffCheck(
        switchOffV: _cutoffNoShow ? null : _cutoffV,
        bankV: t?.bankV ?? _sys(context).bankV,
        chemistry: t?.chemistry ?? _sys(context).chemistry,
        table: app.data.chemistry);
    final cutoffStatus = switch (cutoff.verdict) {
      CutoffVerdict.normal => CheckStatus.ok,
      CutoffVerdict.notChecked => CheckStatus.notChecked,
      CutoffVerdict.low => cutoff.deepDischargeWarning ? CheckStatus.stop : CheckStatus.warning,
      CutoffVerdict.high => CheckStatus.warning,
    };
    return Body(children: [
      if (timing.early && r.outcome != BatteryTestOutcome.inconclusive)
        WarningTile(
          status: CheckStatus.note,
          title: s.t('test.early', {'date': s.date(timing.validFrom!)}),
          body: s.t('test.earlyBody'),
          onHow: () => showHow(context, s.t('test.early', {'date': s.date(timing.validFrom!)}), timing.detail),
        ),
      ResultCard(
        icon: switch (r.outcome) {
          BatteryTestOutcome.consistent => Icons.verified_rounded,
          BatteryTestOutcome.inconclusive => Icons.help_rounded,
          _ => Icons.battery_alert_rounded,
        },
        accent: switch (r.outcome) {
          BatteryTestOutcome.consistent => c.good,
          BatteryTestOutcome.muchLess => c.stop,
          _ => c.warn,
        },
        title: s.t('test.resultTitle'),
        big: r.ratio.isNaN ? '—' : '${s.n(r.ratio * 100)}%',
        sentence: '${s.t(outcomeKey)} ${r.ratio.isNaN ? '' : s.t('test.ratioSentence', {'pct': s.n(r.ratio * 100), 'wh': s.n(r.deliveredWh), 'd': s.duration(r.hours)})}',
        how: r.detail,
        estimate: r.lowAccuracy,
        child: Text(s.t('test.approx'), style: context.tt.bodySmall?.copyWith(color: c.textMuted)),
      ),
      if (r.outcome != BatteryTestOutcome.inconclusive) ...[
        SectionTitle(s.t('test.cutoff'), sub: s.t('test.cutoffSub')),
        if (!_cutoffNoShow)
          SaneNumberField(
            field: 'switchOffV',
            label: s.t('test.cutoffV'),
            unit: 'V',
            onChanged: (v) => setState(() => _cutoffV = v),
          ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: _cutoffNoShow,
          onChanged: (v) => setState(() => _cutoffNoShow = v == true),
          title: Text(s.t('test.cutoffNoShow')),
        ),
        WarningTile(
          status: cutoffStatus,
          title: s.t('test.cutoff.${cutoff.verdict.name}'),
          body: cutoff.deepDischargeWarning ? s.t('test.deepDischarge') : '',
          onHow: () => showHow(context, s.t('test.cutoffV'), cutoff.detail),
        ),
      ],
      const SizedBox(height: Sp.l),
      if (r.outcome != BatteryTestOutcome.inconclusive)
        FilledButton(
          onPressed: () async {
            await app.saveBatteryTestResult(r, cutoff: cutoff, timing: timing);
            if (context.mounted) await askToShare(context, app);
            if (context.mounted) Navigator.pop(context);
          },
          child: Text(s.t('test.save')),
        )
      else
        FilledButton(
          onPressed: () async {
            await app.cancelBatteryTest();
            if (context.mounted) Navigator.pop(context);
          },
          child: Text(s.t('test.repeatLater')),
        ),
      const SizedBox(height: Sp.s),
      Text(s.t('test.recharge'), style: context.tt.bodyMedium?.copyWith(color: c.textMuted)),
    ]);
  }
}
