import 'package:flutter/material.dart';
import 'package:shams_engine/shams_engine.dart';

import '../l10n/s.dart';
import '../state/scope.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

/// Noon check (needs internet): between 11:00 and 14:00, clear sky, battery
/// not full. One number to enter.
class PanelCheckScreen extends StatefulWidget {
  const PanelCheckScreen({super.key});
  @override
  State<PanelCheckScreen> createState() => _PanelCheckScreenState();
}

class _PanelCheckScreenState extends State<PanelCheckScreen> {
  double? actual;
  bool busy = false;
  String? error;
  PanelCheckResult? result;
  Duration? forecastAge;

  /// The forecast file is refreshed every 3 h; older than this is too old
  /// for a "right now" comparison.
  static const maxAge = Duration(hours: 4);

  Future<void> _check() async {
    final app = context.appRead;
    final s = S.of(context);
    final p = app.profile!;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await app.refreshForecast();
      final cur = app.currentForecastHour();
      if (cur == null) throw StateError('no forecast');
      forecastAge = cur.age;
      if (cur.age > maxAge) {
        setState(() => error = s.t('check.stale', {'ago': s.ago(cur.age)}));
        return;
      }
      final pl = app.plan!;
      final cleanedRecently = p.cleanliness?.lastCleaned != null &&
          app.now().difference(p.cleanliness!.lastCleaned!).inDays <= 2;
      setState(() {
        result = noonPanelCheck(
          sys: pl.sys,
          actualW: actual!,
          gti: cur.hour.gti,
          airC: cur.hour.airC,
          at: app.now(),
          gtiIncludesFacing: true,
          cleanliness: pl.cleanliness.value,
          cleanedRecently: cleanedRecently,
        );
      });
    } catch (_) {
      setState(() => error = s.t('check.offline'));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    final app = context.app;
    final h = app.now().hour;
    final inWindow = h >= 11 && h < 14;
    return Scaffold(
      appBar: AppBar(title: Text(s.t('tools.panelCheck'))),
      body: Body(children: [
        Text(s.t('check.intro'), style: context.tt.bodyLarge),
        const SizedBox(height: Sp.m),
        if (!inWindow)
          WarningTile(status: CheckStatus.note, title: s.t('check.window'), body: s.t('check.windowBody')),
        WarningTile(status: CheckStatus.note, title: s.t('check.conditions'), body: s.t('check.conditionsBody')),
        const SizedBox(height: Sp.m),
        SaneNumberField(
          field: 'pvW',
          label: s.t('check.pvW'),
          unit: 'W',
          helper: s.t('check.pvWHelper'),
          onChanged: (v) => setState(() => actual = v),
        ),
        const SizedBox(height: Sp.l),
        FilledButton(
          onPressed: actual == null || busy ? null : _check,
          child: busy
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
              : Text(s.t('check.go')),
        ),
        if (error != null) ...[
          const SizedBox(height: Sp.m),
          WarningTile(status: CheckStatus.notChecked, title: s.t('check.noNet'), body: error!),
        ],
        if (result != null) ...[
          const SizedBox(height: Sp.l),
          ResultCard(
            icon: Icons.solar_power_rounded,
            accent: result!.verdict == PanelCheckVerdict.ok ? c.good : c.warn,
            title: s.t('check.result'),
            big: '${s.n(result!.ratio * 100)}%',
            sentence:
                '${s.t('check.ratio', {'a': s.n(actual!), 'p': s.n(result!.predictedW)})} ${s.t('check.v.${result!.verdict.name}')}',
            how: result!.detail,
            child: Text(
                '${s.t('check.age', {'ago': s.ago(forecastAge ?? Duration.zero)})} · ${s.t('attribution')}',
                style: context.tt.bodySmall?.copyWith(color: c.textMuted)),
            actions: [
              if (result!.verdict == PanelCheckVerdict.low)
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
          ),
        ],
      ]),
    );
  }
}
