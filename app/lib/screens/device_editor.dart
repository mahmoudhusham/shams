import 'package:flutter/material.dart';
import 'package:shams_engine/shams_engine.dart';

import '../l10n/s.dart';
import '../state/scope.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

IconData applianceIcon(String icon) => switch (icon) {
      'fridge' => Icons.kitchen_rounded,
      'water' => Icons.water_drop_rounded,
      'fan' => Icons.mode_fan_off_rounded,
      'cooler' => Icons.air_rounded,
      'ac' => Icons.ac_unit_rounded,
      'bulb' => Icons.lightbulb_rounded,
      'tv' => Icons.tv_rounded,
      'wifi' => Icons.wifi_rounded,
      'phone' => Icons.smartphone_rounded,
      'laptop' => Icons.laptop_rounded,
      'radio' => Icons.radio_rounded,
      'pump' => Icons.water_rounded,
      'washer' => Icons.local_laundry_service_rounded,
      'iron' => Icons.iron_rounded,
      'kettle' => Icons.coffee_maker_rounded,
      'blender' => Icons.blender_rounded,
      'microwave' => Icons.microwave_rounded,
      'stove' => Icons.soup_kitchen_rounded,
      'dryer' => Icons.dry_rounded,
      'sewing' => Icons.content_cut_rounded,
      'camera' => Icons.videocam_rounded,
      'speaker' => Icons.speaker_rounded,
      'medical' => Icons.medical_services_rounded,
      _ => Icons.power_rounded,
    };

/// Editable device list: checkbox (keep / remove), quantity, time chips,
/// hours slider; watts hidden behind "edit watts".
class DeviceListEditor extends StatelessWidget {
  final List<Device> devices;
  final ValueChanged<List<Device>> onChanged;
  const DeviceListEditor({super.key, required this.devices, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final d in devices)
        Padding(
          padding: const EdgeInsets.only(bottom: Sp.s),
          child: DeviceTile(
            device: d,
            onChanged: (n) => onChanged([for (final x in devices) x.id == d.id ? n : x]),
            onRemove: () => onChanged([for (final x in devices) if (x.id != d.id) x]),
          ),
        ),
      OutlinedButton.icon(
        onPressed: () async {
          final picked = await pickAppliance(context);
          if (picked != null && context.mounted) {
            onChanged([...devices, context.appRead.deviceFromAppliance(picked)]);
          }
        },
        icon: const Icon(Icons.add_rounded),
        label: Text(s.t('devices.add')),
      ),
    ]);
  }
}

Future<Appliance?> pickAppliance(BuildContext context) => showModalBottomSheet<Appliance>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => const _AppliancePicker(),
    );

class _AppliancePicker extends StatefulWidget {
  const _AppliancePicker();
  @override
  State<_AppliancePicker> createState() => _AppliancePickerState();
}

class _AppliancePickerState extends State<_AppliancePicker> {
  String q = '';
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final all = context.appRead.data.appliances;
    final list = all
        .where((a) =>
            q.isEmpty ||
            normalizeSearch(a.nameAr).contains(normalizeSearch(q)) ||
            normalizeSearch(a.nameEn).contains(normalizeSearch(q)))
        .toList();
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.8,
      maxChildSize: 0.95,
      builder: (ctx, scroll) => Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Sp.l, 0, Sp.l, Sp.s),
          child: TextField(
            autofocus: false,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search_rounded),
              labelText: s.t('devices.search'),
            ),
            onChanged: (v) => setState(() => q = v),
          ),
        ),
        Expanded(
          child: ListView.builder(
            controller: scroll,
            itemCount: list.length,
            itemBuilder: (ctx, i) {
              final a = list[i];
              return ListTile(
                leading: Icon(applianceIcon(a.icon)),
                title: Text(s.ar ? a.nameAr : a.nameEn),
                subtitle: Text('${s.n(a.watts)} W', textDirection: TextDirection.ltr),
                onTap: () => Navigator.pop(context, a),
              );
            },
          ),
        ),
      ]),
    );
  }
}

class DeviceTile extends StatefulWidget {
  final Device device;
  final ValueChanged<Device> onChanged;
  final VoidCallback onRemove;
  const DeviceTile({super.key, required this.device, required this.onChanged, required this.onRemove});
  @override
  State<DeviceTile> createState() => _DeviceTileState();
}

class _DeviceTileState extends State<DeviceTile> {
  bool _open = false;
  bool _watts = false;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    final d = widget.device;
    final app = context.appRead.data.appliance(d.kind);
    final name = s.appliance(app, d);
    final summary = s.t('devices.summary', {
      'qty': s.n(d.qty),
      'when': s.t('block.${d.block.name}'),
      'h': s.nn(d.hours),
    });
    return Card(
      child: Column(children: [
        InkWell(
          borderRadius: BorderRadius.circular(Sp.cardRadius),
          onTap: () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Sp.s, Sp.s, Sp.m, Sp.s),
            child: Row(children: [
              Checkbox(
                value: true,
                onChanged: (_) => widget.onRemove(),
                semanticLabel: s.t('devices.keep', {'name': name}),
              ),
              Icon(applianceIcon(app?.icon ?? 'plug'), color: c.textMuted),
              const SizedBox(width: Sp.m),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(name, style: context.tt.titleMedium),
                  Text(summary, style: context.tt.bodySmall?.copyWith(color: c.textMuted)),
                ]),
              ),
              Icon(_open ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                  semanticLabel: s.t(_open ? 'collapse' : 'expand')),
            ]),
          ),
        ),
        AnimatedSize(
          duration: Motion.base,
          curve: Motion.curve,
          child: !_open
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.fromLTRB(Sp.l, 0, Sp.l, Sp.l),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(s.t('devices.howMany'), style: context.tt.labelLarge),
                    const SizedBox(height: Sp.xs),
                    CountStepper(
                      value: d.qty,
                      min: 1,
                      max: 40,
                      label: s.t('devices.howMany'),
                      onChanged: (v) => widget.onChanged(d.copyWith(qty: v)),
                    ),
                    const SizedBox(height: Sp.m),
                    Text(s.t('devices.when'), style: context.tt.labelLarge),
                    const SizedBox(height: Sp.xs),
                    ChoiceChips<TimeBlock>(
                      values: TimeBlock.values,
                      selected: d.block,
                      unknown: false,
                      label: (b) => s.t('block.${b.name}'),
                      onSelected: (b) {
                        if (b == null) return;
                        widget.onChanged(d.copyWith(
                            block: b, hours: b == TimeBlock.allDay ? 24 : (d.hours >= 24 ? 6 : d.hours)));
                      },
                    ),
                    const SizedBox(height: Sp.m),
                    Text(s.t('devices.hours', {'h': s.nn(d.hours)}), style: context.tt.labelLarge),
                    Slider(
                      value: d.hours.clamp(0.5, 24),
                      min: 0.5,
                      max: 24,
                      divisions: 47,
                      label: s.nn(d.hours),
                      semanticFormatterCallback: (v) => s.t('devices.hours', {'h': s.nn(v)}),
                      onChanged: (v) => widget.onChanged(d.copyWith(hours: v)),
                    ),
                    if (!_watts)
                      TextButton.icon(
                        onPressed: () => setState(() => _watts = true),
                        icon: const Icon(Icons.edit_rounded, size: 18),
                        label: Text(s.t('devices.editWatts', {'w': s.n(d.watts)})),
                      )
                    else
                      SaneNumberField(
                        field: 'deviceW',
                        label: s.t('devices.watts'),
                        unit: 'W',
                        initial: d.watts,
                        helper: d.isFridge ? s.t('devices.fridgeHelper') : null,
                        onChanged: (v) {
                          if (v != null && v > 0) widget.onChanged(d.copyWith(watts: v));
                        },
                      ),
                  ]),
                ),
        ),
      ]),
    );
  }
}
