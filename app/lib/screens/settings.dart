import 'package:flutter/material.dart';
import 'package:shams_engine/shams_engine.dart';

import 'share_dialog.dart';
import '../l10n/s.dart';
import '../state/app_state.dart';
import '../state/scope.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    final app = context.app;
    final st = app.settings;
    final k = st.constants.toJson();
    return Scaffold(
      appBar: AppBar(title: Text(s.t('settings'))),
      body: Body(children: [
        SectionTitle(s.t('set.language')),
        ChoiceChips<String>(
          values: const ['ar', 'en'],
          selected: st.lang,
          unknown: false,
          label: (l) => l == 'ar' ? 'عربي' : 'English',
          onSelected: (l) => app.updateSettings(st.copyWith(lang: l)),
        ),
        SectionTitle(s.t('set.theme')),
        ChoiceChips<ThemeChoice>(
          values: ThemeChoice.values,
          selected: st.theme,
          unknown: false,
          label: (t) => s.t('set.theme.${t.name}'),
          onSelected: (t) => app.updateSettings(st.copyWith(theme: t)),
        ),
        const SizedBox(height: Sp.s),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: st.largeText,
          title: Text(s.t('set.largeText')),
          onChanged: (v) => app.updateSettings(st.copyWith(largeText: v)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: st.notifications,
          title: Text(s.t('set.notifications')),
          subtitle: Text(s.t('set.notificationsSub'), style: TextStyle(color: c.textMuted)),
          onChanged: (v) => app.updateSettings(st.copyWith(notifications: v)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: st.dailyLogPrompt,
          title: Text(s.t('set.dailyLog')),
          onChanged: (v) => app.updateSettings(st.copyWith(dailyLogPrompt: v)),
        ),
        SectionTitle(s.t('set.profiles')),
        for (final p in app.profiles)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(p.name),
            subtitle: Text(app.data.area(p.areaId) == null ? '' : s.areaName(app.data.area(p.areaId)!)),
            trailing: app.profiles.length > 1
                ? IconButton(
                    tooltip: s.t('set.deleteProfile'),
                    icon: const Icon(Icons.delete_outline_rounded),
                    onPressed: () async {
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: Text(s.t('set.deleteProfileQ', {'name': p.name})),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(s.t('cancel'))),
                            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(s.t('delete'))),
                          ],
                        ),
                      );
                      if (ok == true) await app.deleteProfile(p.id);
                    },
                  )
                : null,
          ),
        if (app.profile != null) ...[
          SectionTitle(s.t('set.area')),
          DropdownButtonFormField<String>(
            initialValue: app.profile!.areaId,
            isExpanded: true,
            items: [
              for (final a in app.data.areas)
                DropdownMenuItem(value: a.id, child: Text('${s.areaName(a)} — ${s.stateName(a)}')),
            ],
            onChanged: (id) async {
              if (id == null) return;
              await app.update((p) => p.copyWith(areaId: id));
              app.refreshForecast();
            },
          ),
        ],
        SectionTitle(s.t('set.constants'), sub: s.t('set.constantsSub')),
        for (final key in EngineConstants.editableRanges.keys)
          _ConstantRow(
            key: ValueKey('$key-${k[key]}'),
            name: key,
            value: k[key]!,
            range: EngineConstants.editableRanges[key]!,
            onChanged: (v) => app.updateSettings(st.copyWith(constants: st.constants.copyWithMap({key: v}))),
          ),
        TextButton(
          onPressed: () => app.updateSettings(st.copyWith(constants: EngineConstants.defaults)),
          child: Text(s.t('set.resetConstants')),
        ),
        SectionTitle(s.t('set.share'), sub: s.t('set.shareSub')),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: st.shareEnabled,
          onChanged: app.canShare ? (v) => app.setSharing(v) : null,
          title: Text(s.t('set.share')),
          subtitle: Text(!app.canShare
              ? s.t('set.shareInstaller')
              : app.shareQueue.isEmpty
                  ? ''
                  : s.t('set.shareQueued', {'n': app.shareQueue.length})),
        ),
        if (app.canShare) SharePreview(app: app),
        SectionTitle(s.t('set.about')),
        Text(s.t('set.aboutBody'), style: context.tt.bodyMedium),
        const SizedBox(height: Sp.s),
        Text(s.t('attribution'), style: context.tt.bodySmall?.copyWith(color: c.textMuted)),
        Text(s.t('footer.climate'), style: context.tt.bodySmall?.copyWith(color: c.textMuted)),
      ]),
    );
  }
}

class _ConstantRow extends StatelessWidget {
  final String name;
  final double value;
  final List<double> range;
  final ValueChanged<double> onChanged;
  const _ConstantRow({super.key, required this.name, required this.value, required this.range, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final pct = range[1] <= 1.0 && name != 'dustSlope';
    final shown = pct ? '${s.n(value * 100, name == 'soilingPerDay' ? 1 : 0)}%' : s.nn(value);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: Text(s.explainLabel(name), style: context.tt.bodyLarge)),
        Text(shown, style: context.tt.labelLarge, textDirection: TextDirection.ltr),
      ]),
      Slider(
        value: value.clamp(range[0], range[1]),
        min: range[0],
        max: range[1],
        divisions: 40,
        semanticFormatterCallback: (_) => shown,
        onChanged: onChanged,
      ),
    ]);
  }
}
