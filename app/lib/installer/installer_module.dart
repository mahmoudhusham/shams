import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shams_engine/shams_engine.dart';

import '../l10n/s.dart';
import '../l10n/strings_ar.dart';
import '../l10n/strings_en.dart';
import '../state/app_state.dart';
import '../state/installer_hook.dart';
import '../state/scope.dart';
import '../ui/theme.dart';
import 'activation.dart';
import 'installer_screens.dart';
import 'installer_store.dart';

/// Installer mode for the `direct` build.
class DirectInstaller implements InstallerModule {
  final String publicKey;
  DirectInstaller({this.publicKey = kInstallerPublicKey});

  InstallerStore? _store;
  InstallerStore storeFor(AppState app) =>
      _store ??= InstallerStore(app.services.store, app.services.clock, publicKey: publicKey);

  @override
  Widget entryTile(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    return Card(
      child: ListTile(
        key: const Key('installerEntry'),
        contentPadding: const EdgeInsets.symmetric(horizontal: Sp.l, vertical: Sp.xs),
        leading: Icon(Icons.engineering_rounded, color: c.sun),
        title: Text(s.t('inst.entry'), style: context.tt.titleMedium),
        subtitle: Text(s.t('inst.entrySub')),
        onTap: () async {
          final app = context.appRead;
          final store = storeFor(app);
          await store.load();
          if (store.activated) {
            await app.setInstallerMode(true);
          } else if (context.mounted) {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => ActivationScreen(store: store)));
          }
        },
      ),
    );
  }

  @override
  Widget home(BuildContext context) => InstallerHomeScreen(store: storeFor(context.appRead));

  /// "Battery near 80%" / "panels likely dusty after a storm", from the
  /// ageing and soiling models run on climatology. At most one per day
  /// (shared limit) and once per customer and kind every 30 days.
  @override
  Future<({String title, String body})?> dailyReminder(AppState app) async {
    final store = storeFor(app);
    await store.load();
    final now = app.now();
    final raw = await app.services.store.read('installer.reminded');
    final reminded = raw == null ? <String, dynamic>{} : Map<String, dynamic>.from(jsonDecode(raw) as Map);
    final m = app.settings.lang == 'en' ? kEn : kAr;
    String t(String k, Map<String, Object> a) {
      var v = m[k] ?? kEn[k] ?? k;
      a.forEach((x, y) => v = v.replaceAll('{$x}', '$y'));
      return v;
    }

    for (final (i, cu) in store.customers.indexed) {
      final p = cu.system;
      if (p.areaId == null) continue;
      final name = (cu.name?.trim().isNotEmpty ?? false) ? cu.name!.trim() : t('inst.unnamed', {'n': i + 1});
      final lastVisit = cu.reports.isEmpty ? cu.createdAt : cu.reports.last.createdAt;
      final plan = buildPlan(PlanInputs(
        profile: p.copyWith(cleanliness: p.cleanliness ?? CleanlinessState(value: 1, asOf: lastVisit)),
        now: now,
        climatology: app.data.climatology[p.areaId],
        chemistry: app.data.chemistry,
        c: app.settings.constants,
      ));
      bool due(String kind) {
        final last = reminded['${cu.id}:$kind'];
        return last == null || now.difference(DateTime.parse(last as String)).inDays >= 30;
      }

      ({String title, String body})? r;
      String? kind;
      if (plan.health.health <= 0.82 && due('battery')) {
        kind = 'battery';
        r = (
          title: t('inst.reminderBattery', {'name': name}),
          body: t('inst.reminderBatteryBody', {'pct': (plan.health.health * 100).round()})
        );
      } else if (plan.warnings.any((w) => w.kind == WarningKind.cleanPanels) && due('dust')) {
        kind = 'dust';
        r = (title: t('inst.reminderDust', {'name': name}), body: t('inst.reminderDustBody', {}));
      }
      if (r != null) {
        reminded['${cu.id}:$kind'] = now.toIso8601String();
        await app.services.store.write('installer.reminded', jsonEncode(reminded));
        return r;
      }
    }
    return null;
  }
}
