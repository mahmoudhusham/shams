import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shams_engine/shams_engine.dart';

import '../l10n/s.dart';
import '../state/app_state.dart';
import '../ui/theme.dart';

/// The exact payload (or why this test is not sent), in a readable box.
class SharePreview extends StatelessWidget {
  final AppState app;
  final BatteryTestRecord? test;
  const SharePreview({super.key, required this.app, this.test});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    final t = test ?? (app.profile?.batteryTests.isEmpty ?? true ? null : app.profile!.batteryTests.last);
    if (t == null) return Text(s.t('share.noTestYet'), style: context.tt.bodyMedium);
    final pv = app.sharePreview(t);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(s.t('share.preview'), style: context.tt.titleSmall),
      const SizedBox(height: Sp.xs),
      if (pv.payload == null)
        Text(s.t('share.notSent.${pv.why.name}'), style: context.tt.bodyMedium?.copyWith(color: c.warn))
      else
        Container(
          padding: const EdgeInsets.all(Sp.s),
          decoration: BoxDecoration(
            color: c.border.withValues(alpha: 0.25),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: SelectableText(
              const JsonEncoder.withIndent('  ').convert(pv.payload),
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ),
        ),
    ]);
  }
}

/// Asked once, after the first completed battery test.
Future<void> askToShare(BuildContext context, AppState app) async {
  if (!app.shouldAskToShare) return;
  final s = S.of(context);
  final yes = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(s.t('share.ask.title')),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(s.t('share.ask.body')),
          const SizedBox(height: Sp.m),
          SharePreview(app: app),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(s.t('share.no'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(s.t('share.yes'))),
      ],
    ),
  );
  if (yes == true) {
    await app.setSharing(true);
    final last = app.profile?.batteryTests.lastOrNull;
    if (last != null) await app.queueForSharing(last);
  } else {
    await app.markShareAsked();
  }
}
