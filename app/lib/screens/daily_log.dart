import 'package:flutter/material.dart';

import '../l10n/s.dart';
import '../state/scope.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

/// "What does your inverter show for today's solar kWh?" — one number.
/// Skipping is fine.
class DailyLogScreen extends StatefulWidget {
  const DailyLogScreen({super.key});
  @override
  State<DailyLogScreen> createState() => _DailyLogScreenState();
}

class _DailyLogScreenState extends State<DailyLogScreen> {
  double? kwh;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    final app = context.app;
    final logs = [...app.profile!.dailyLogs]..sort((a, b) => b.date.compareTo(a.date));
    return Scaffold(
      appBar: AppBar(title: Text(s.t('tools.log'))),
      body: Body(children: [
        Text(s.t('log.question'), style: context.tt.headlineSmall),
        const SizedBox(height: Sp.s),
        Text(s.t('log.sub'), style: context.tt.bodyMedium?.copyWith(color: c.textMuted)),
        const SizedBox(height: Sp.l),
        SaneNumberField(
          field: 'dailyKWh',
          label: s.t('log.field'),
          unit: 'kWh',
          onChanged: (v) => setState(() => kwh = v),
        ),
        const SizedBox(height: Sp.l),
        FilledButton(
          onPressed: kwh == null
              ? null
              : () async {
                  await app.addDailyLog(kwh!);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.t('log.saved'))));
                    Navigator.pop(context);
                  }
                },
          child: Text(s.t('save')),
        ),
        TextButton(onPressed: () => Navigator.pop(context), child: Text(s.t('log.skip'))),
        if (logs.isNotEmpty) ...[
          SectionTitle(s.t('log.history')),
          for (final l in logs.take(14))
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(s.date(l.date)),
              trailing: Text(
                  s.t('log.row', {'a': s.n(l.actualKWh, 1), 'p': s.n(l.predictedKWh, 1)}),
                  textDirection: TextDirection.ltr),
            ),
        ],
      ]),
    );
  }
}
