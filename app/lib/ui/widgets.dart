import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:shams_engine/shams_engine.dart';

import '../l10n/s.dart';
import '../state/scope.dart';
import 'theme.dart';

// ------------------------------------------------------------ badges

class EstimateBadge extends StatelessWidget {
  final String? label;
  const EstimateBadge({super.key, this.label});
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    return Semantics(
      label: label ?? s.t('estimate'),
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: c.warn, width: 1.5),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.tune_rounded, size: 14, color: c.warn),
            const SizedBox(width: 4),
            Flexible(
              child: Text(label ?? s.t('estimate'),
                  overflow: TextOverflow.ellipsis,
                  style: context.tt.bodySmall?.copyWith(color: c.text, fontWeight: FontWeight.w600)),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Status pill — icon + word, never colour alone.
class StatusPill extends StatelessWidget {
  final CheckStatus status;
  const StatusPill(this.status, {super.key});
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    final (color, icon) = switch (status) {
      CheckStatus.ok => (c.good, Icons.check_circle_rounded),
      CheckStatus.note => (c.textMuted, Icons.info_rounded),
      CheckStatus.warning => (c.warn, Icons.warning_amber_rounded),
      CheckStatus.stop => (c.stop, Icons.dangerous_rounded),
      CheckStatus.notChecked => (c.textMuted, Icons.help_outline_rounded),
    };
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 18, color: color),
      const SizedBox(width: 4),
      Text(s.t('status.${status.name}'),
          style: context.tt.labelMedium?.copyWith(color: c.text, fontWeight: FontWeight.w700)),
    ]);
  }
}

// ------------------------------------------------------------ how sheet

/// "How was this calculated?" bottom sheet: inputs, assumptions, constants,
/// steps — every number on screen can open one.
Future<void> showHow(BuildContext context, String title, Explained ex,
    {List<Widget> extra = const []}) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      maxChildSize: 0.95,
      builder: (ctx, scroll) => HowView(title: title, ex: ex, scroll: scroll, extra: extra),
    ),
  );
}

class HowView extends StatelessWidget {
  final String title;
  final Explained ex;
  final ScrollController? scroll;
  final List<Widget> extra;
  const HowView({super.key, required this.title, required this.ex, this.scroll, this.extra = const []});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    // De-duplicate repeated lines (same key + kind).
    final seen = <String>{};
    final lines = [
      for (final l in ex.lines)
        if (seen.add('${l.kind.name}:${l.key}:${l.value}:${l.text}')) l
    ];
    Widget section(LineKind k, String heading) {
      final ls = lines.where((l) => l.kind == k).toList();
      if (ls.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: Sp.l),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(heading, style: context.tt.titleMedium?.copyWith(color: c.textMuted)),
          const SizedBox(height: Sp.s),
          for (final l in ls) _LineRow(l),
        ]),
      );
    }

    return ListView(
      controller: scroll,
      padding: const EdgeInsets.fromLTRB(Sp.xl, 0, Sp.xl, Sp.xxxl),
      children: [
        Text(s.t('how.title'), style: context.tt.bodyMedium?.copyWith(color: c.textMuted)),
        const SizedBox(height: Sp.xs),
        Text(title, style: context.tt.headlineSmall),
        const SizedBox(height: Sp.m),
        if (s.has('f.${ex.formulaKey}'))
          Container(
            padding: const EdgeInsets.all(Sp.l),
            decoration: BoxDecoration(
              color: c.surfaceRaised,
              borderRadius: BorderRadius.circular(Sp.chipRadius),
            ),
            child: Text(s.t('f.${ex.formulaKey}'), style: context.tt.bodyLarge),
          ),
        if (ex.isEstimate)
          Padding(
            padding: const EdgeInsets.only(top: Sp.m),
            child: Row(children: [
              const EstimateBadge(),
              const SizedBox(width: Sp.s),
              Expanded(child: Text(s.t('how.estimateNote'), style: context.tt.bodySmall?.copyWith(color: c.textMuted))),
            ]),
          ),
        section(LineKind.input, s.t('how.inputs')),
        section(LineKind.assumption, s.t('how.assumptions')),
        section(LineKind.step, s.t('how.steps')),
        section(LineKind.constant, s.t('how.constants')),
        section(LineKind.result, s.t('how.result')),
        ...extra,
        const SizedBox(height: Sp.l),
        Text(s.t('how.editConstants'), style: context.tt.bodySmall?.copyWith(color: c.textMuted)),
      ],
    );
  }
}

/// Unit-less lines that are fractions and read better as percentages.
const _kFractionKeys = {
  'batteryHealth', 'cleanliness', 'avgCleanliness', 'dod', 'endOfLife', 'inverterEff',
  'systemLoss', 'peakFraction', 'lowRatio', 'dustFloor', 'health',
};

class _LineRow extends StatelessWidget {
  final ExplainLine l;
  const _LineRow(this.l);
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    String value;
    if (l.value != null) {
      final v = l.value!;
      if (l.unit.isEmpty && _kFractionKeys.contains(l.key)) {
        value = s.pct(v); // 0.9 → "90%"
      } else {
        // Whole numbers stay whole ("35 W", not "35.0 W"); otherwise up to
        // 2 decimals below 10, 1 below 100, none above.
        final d = v == v.roundToDouble() || v.abs() >= 100 ? 0 : (v.abs() >= 10 ? 1 : 2);
        var t = s.n(v, d);
        if (t.contains('.')) t = t.replaceFirst(RegExp(r'\.?0+$'), '');
        value = '$t${l.unit.isEmpty ? '' : ' ${l.unit}'}';
      }
      if (l.text != null) value = '$value (${_text(s, l.text!)})';
    } else {
      value = l.text == null ? (l.estimated ? s.t('dontKnow') : '—') : _text(s, l.text!);
    }
    var label = s.explainLabel(l.key);
    if (l.key.startsWith('device:')) {
      final app = context.appRead.data.appliance(l.key.substring(7));
      label = app == null ? label : (s.ar ? app.nameAr : app.nameEn);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: Text(label, style: context.tt.bodyMedium)),
        const SizedBox(width: Sp.m),
        Flexible(
          child: Text(value,
              textAlign: TextAlign.end,
              textDirection: TextDirection.ltr,
              style: context.tt.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [ui.FontFeature.tabularFigures()])),
        ),
        if (l.estimated) ...[
          const SizedBox(width: Sp.s),
          Tooltip(
            message: s.t('estimate'),
            child: Icon(Icons.tune_rounded, size: 16, color: c.warn, semanticLabel: s.t('estimate')),
          ),
        ],
      ]),
    );
  }

  String _text(S s, String t) => s.has('v.$t') ? s.t('v.$t') : t;
}

// ------------------------------------------------------------ result card

/// Title row (icon, title, how?, read aloud, share), one big value, one
/// plain sentence, optional body. Wrapped in a RepaintBoundary for sharing.
class ResultCard extends StatefulWidget {
  final IconData icon;
  final String title;
  final String? big;
  final String sentence;
  final Explained? how;
  final String? howTitle;
  final bool estimate;
  final Widget? child;
  final List<Widget> actions;
  final bool shareable;
  final Color? accent;
  const ResultCard({
    super.key,
    required this.icon,
    required this.title,
    this.big,
    required this.sentence,
    this.how,
    this.howTitle,
    this.estimate = false,
    this.child,
    this.actions = const [],
    this.shareable = true,
    this.accent,
  });

  @override
  State<ResultCard> createState() => _ResultCardState();
}

class _ResultCardState extends State<ResultCard> {
  final _key = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    final speakText = [widget.title, if (widget.big != null) widget.big!, widget.sentence].join('. ');
    return RepaintBoundary(
      key: _key,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.l, Sp.s, Sp.xl),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              ExcludeSemantics(child: Icon(widget.icon, color: widget.accent ?? c.sun, size: 24)),
              const SizedBox(width: Sp.m),
              Expanded(child: Text(widget.title, style: context.tt.titleMedium)),
              ReadAloudButton(text: speakText),
              if (widget.shareable) ShareButton(boundaryKey: _key, text: speakText),
            ]),
            Padding(
              padding: const EdgeInsetsDirectional.only(end: Sp.m),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (widget.estimate)
                  const Padding(
                    padding: EdgeInsets.only(top: Sp.xs),
                    child: Align(alignment: AlignmentDirectional.centerStart, child: EstimateBadge()),
                  ),
                if (widget.big != null) ...[
                  const SizedBox(height: Sp.s),
                  _HowTap(
                    how: widget.how,
                    title: widget.howTitle ?? widget.title,
                    child: Text(widget.big!,
                        style: context.tt.displaySmall?.copyWith(
                            fontFeatures: const [ui.FontFeature.tabularFigures()])),
                  ),
                ],
                const SizedBox(height: Sp.s),
                Text(widget.sentence, style: context.tt.bodyLarge),
                if (widget.child != null) ...[const SizedBox(height: Sp.l), widget.child!],
                if (widget.how != null || widget.actions.isNotEmpty) ...[
                  const SizedBox(height: Sp.s),
                  Wrap(spacing: Sp.s, runSpacing: 0, children: [
                    if (widget.how != null)
                      TextButton.icon(
                        onPressed: () => showHow(context, widget.howTitle ?? widget.title, widget.how!),
                        icon: const Icon(Icons.calculate_outlined, size: 20),
                        label: Text(s.t('how.link')),
                      ),
                    ...widget.actions,
                  ]),
                ],
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _HowTap extends StatelessWidget {
  final Explained? how;
  final String title;
  final Widget child;
  const _HowTap({required this.how, required this.title, required this.child});
  @override
  Widget build(BuildContext context) {
    if (how == null) return child;
    return Semantics(
      button: true,
      hint: S.of(context).t('how.link'),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => showHow(context, title, how!),
        child: child,
      ),
    );
  }
}

class ReadAloudButton extends StatelessWidget {
  final String text;
  const ReadAloudButton({super.key, required this.text});
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return IconButton(
      tooltip: s.t('readAloud'),
      icon: const Icon(Icons.volume_up_rounded),
      onPressed: () => context.appRead.services.speaker.speak(text, lang: s.lang),
    );
  }
}

class ShareButton extends StatelessWidget {
  final GlobalKey boundaryKey;
  final String text;
  const ShareButton({super.key, required this.boundaryKey, required this.text});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return IconButton(
      tooltip: s.t('share'),
      icon: const Icon(Icons.share_rounded),
      onPressed: () async {
        final app = context.appRead;
        final full = '$text\n\n${s.t('share.footer')}';
        try {
          final ro = boundaryKey.currentContext?.findRenderObject();
          if (ro is RenderRepaintBoundary) {
            final img = await ro.toImage(pixelRatio: 2.5);
            final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
            if (bytes != null) {
              await app.services.sharer.shareImage(bytes.buffer.asUint8List(), full);
              return;
            }
          }
        } catch (_) {/* fall back to text */}
        await app.services.sharer.shareText(full);
      },
    );
  }
}

// ------------------------------------------------------------ choices

/// One-of chips. [unknown] adds the "I don't know" chip (value null).
class ChoiceChips<T> extends StatelessWidget {
  final List<T> values;
  final T? selected;
  final bool unknownSelected;
  final String Function(T) label;
  final ValueChanged<T?> onSelected;
  final bool unknown;
  const ChoiceChips({
    super.key,
    required this.values,
    required this.selected,
    required this.label,
    required this.onSelected,
    this.unknown = true,
    this.unknownSelected = false,
  });

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Wrap(spacing: Sp.s, runSpacing: Sp.s, children: [
      for (final v in values)
        ChoiceChip(
          label: Text(label(v)),
          selected: v == selected,
          onSelected: (_) => onSelected(v),
        ),
      if (unknown)
        ChoiceChip(
          label: Text(s.t('dontKnow')),
          selected: unknownSelected,
          onSelected: (_) => onSelected(null),
        ),
    ]);
  }
}

Widget _tick(ShamsColors c) => PositionedDirectional(
      top: -4,
      end: -4,
      child: Icon(Icons.check_circle_rounded, color: c.sun, size: 22),
    );

/// Large selectable picture card.
class PictureCard extends StatelessWidget {
  final Widget picture;
  final String label;
  final String? caption;
  final bool selected;
  final VoidCallback onTap;
  const PictureCard({
    super.key,
    required this.picture,
    required this.label,
    this.caption,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: AnimatedContainer(
        duration: Motion.fast,
        curve: Motion.curve,
        decoration: BoxDecoration(
          color: selected ? c.sun.withValues(alpha: 0.10) : c.surface,
          borderRadius: BorderRadius.circular(Sp.cardRadius - 4),
          border: Border.all(color: selected ? c.sun : c.border, width: selected ? 2.5 : 1.5),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(Sp.cardRadius - 4),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(Sp.m),
              // In a fixed-size grid cell the picture shrinks so the label
              // always fits (large text, long Arabic labels).
              child: LayoutBuilder(builder: (context, box) {
                final pic = ExcludeSemantics(child: SizedBox(height: 72, child: Center(child: picture)));
                final bounded = box.hasBoundedHeight;
                return Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
                bounded
                    ? Flexible(child: FittedBox(child: Stack(clipBehavior: Clip.none, children: [pic, if (selected) _tick(c)])))
                    : Stack(clipBehavior: Clip.none, children: [pic, if (selected) _tick(c)]),
                const SizedBox(height: Sp.s),
                ExcludeSemantics(
                  child: Text(label,
                      textAlign: TextAlign.center,
                      style: context.tt.labelLarge,
                      overflow: TextOverflow.ellipsis,
                      maxLines: 2),
                ),
                if (caption != null)
                  ExcludeSemantics(
                    child: Text(caption!,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.tt.bodySmall?.copyWith(color: c.textMuted)),
                  ),
              ]);
              }),
            ),
          ),
        ),
      ),
    );
  }
}

class CountStepper extends StatelessWidget {
  final int value;
  final int min, max;
  final ValueChanged<int> onChanged;
  final String label;
  const CountStepper(
      {super.key, required this.value, required this.onChanged, required this.label, this.min = 1, this.max = 60});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    Widget btn(IconData i, String tip, VoidCallback? f) => SizedBox(
          width: 56,
          height: 56,
          child: IconButton.outlined(
            tooltip: tip,
            onPressed: f,
            icon: Icon(i),
            style: IconButton.styleFrom(side: BorderSide(color: c.border, width: 1.5)),
          ),
        );
    return Semantics(
      label: label,
      value: s.n(value),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        btn(Icons.remove_rounded, s.t('less'), value > min ? () => onChanged(value - 1) : null),
        SizedBox(
          width: 72,
          child: Text(s.n(value),
              textAlign: TextAlign.center,
              style: context.tt.displaySmall,
              semanticsLabel: s.n(value)),
        ),
        btn(Icons.add_rounded, s.t('more'), value < max ? () => onChanged(value + 1) : null),
      ]),
    );
  }
}

// ------------------------------------------------------------ number field

/// Number field with a sanity range: out-of-range values ask "did you mean
/// …?". Has an "I don't know" button when [onUnknown] is given.
class SaneNumberField extends StatefulWidget {
  final String field; // key into kSanity
  final String label;
  final String? unit;
  final String? helper;
  final double? initial;
  final ValueChanged<double?> onChanged;
  final VoidCallback? onUnknown;
  final bool decimal;
  const SaneNumberField({
    super.key,
    required this.field,
    required this.label,
    required this.onChanged,
    this.unit,
    this.helper,
    this.initial,
    this.onUnknown,
    this.decimal = true,
  });

  @override
  State<SaneNumberField> createState() => _SaneNumberFieldState();
}

class _SaneNumberFieldState extends State<SaneNumberField> {
  late final TextEditingController _ctl;
  double? _suggest;
  bool _outOfRange = false;

  @override
  void initState() {
    super.initState();
    final v = widget.initial;
    _ctl = TextEditingController(
        text: v == null ? '' : (v == v.roundToDouble() ? v.toInt().toString() : v.toString()));
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  static double? parse(String s) {
    const ar = '٠١٢٣٤٥٦٧٨٩';
    final b = StringBuffer();
    for (final ch in s.split('')) {
      final i = ar.indexOf(ch);
      b.write(i >= 0 ? '$i' : (ch == '٫' || ch == ',') ? '.' : ch);
    }
    return double.tryParse(b.toString().trim());
  }

  void _changed(String text) {
    final v = parse(text);
    if (v == null) {
      setState(() {
        _suggest = null;
        _outOfRange = false;
      });
      widget.onChanged(null);
      return;
    }
    final r = checkSanity(widget.field, v);
    setState(() {
      _outOfRange = !r.ok;
      _suggest = r.suggestion;
    });
    widget.onChanged(v);
  }

  void _accept(double v) {
    final t = v == v.roundToDouble() ? v.toInt().toString() : v.toString();
    _ctl.text = t;
    _changed(t);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    final range = kSanity[widget.field];
    // With an "I don't know" button beside the field, the label sits above
    // it (full width, wraps) instead of being truncated inside the field.
    final labelAbove = widget.onUnknown != null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (labelAbove)
        Padding(
          padding: const EdgeInsets.only(bottom: Sp.xs),
          child: Text(widget.label, style: context.tt.labelLarge),
        ),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Semantics(
           label: labelAbove ? widget.label : null,
           child: TextField(
            controller: _ctl,
            keyboardType: TextInputType.numberWithOptions(decimal: widget.decimal),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9٠-٩.,٫\-]'))],
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
              labelText: labelAbove ? null : widget.label,
              suffixText: widget.unit,
              helperText: widget.helper,
              helperMaxLines: 3,
            ),
            onChanged: _changed,
          ),
          ),
        ),
        if (widget.onUnknown != null) ...[
          const SizedBox(width: Sp.s),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: OutlinedButton(
              onPressed: () {
                _ctl.clear();
                setState(() {
                  _suggest = null;
                  _outOfRange = false;
                });
                widget.onUnknown!();
              },
              child: Text(s.t('dontKnow')),
            ),
          ),
        ],
      ]),
      AnimatedSize(
        duration: Motion.base,
        curve: Motion.curve,
        child: _outOfRange
            ? Padding(
                padding: const EdgeInsets.only(top: Sp.s),
                child: Container(
                  padding: const EdgeInsets.all(Sp.m),
                  decoration: BoxDecoration(
                    color: c.warn.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(Sp.chipRadius),
                    border: Border.all(color: c.warn),
                  ),
                  child: Row(children: [
                    Icon(Icons.help_rounded, color: c.warn),
                    const SizedBox(width: Sp.s),
                    Expanded(
                      child: Text(
                        _suggest != null
                            ? s.t('sanity.didYouMean', {'v': s.nn(_suggest!), 'u': widget.unit ?? ''})
                            : s.t('sanity.unusual', {
                                'min': s.nn(range?.min ?? 0),
                                'max': s.nn(range?.max ?? 0),
                                'u': widget.unit ?? ''
                              }),
                        style: context.tt.bodyMedium,
                      ),
                    ),
                    if (_suggest != null)
                      TextButton(
                        onPressed: () => _accept(_suggest!),
                        child: Text(s.t('sanity.yesUse', {'v': s.nn(_suggest!)})),
                      ),
                  ]),
                ),
              )
            : const SizedBox(width: double.infinity),
      ),
    ]);
  }
}

// ------------------------------------------------------------ layout bits

class SectionTitle extends StatelessWidget {
  final String text;
  final String? sub;
  const SectionTitle(this.text, {super.key, this.sub});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: Sp.xxl, bottom: Sp.s),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Semantics(header: true, child: Text(text, style: context.tt.titleLarge)),
          if (sub != null) ...[
            const SizedBox(height: Sp.xs),
            Text(sub!, style: context.tt.bodyMedium?.copyWith(color: context.c.textMuted)),
          ],
        ]),
      );
}

/// Screen body with readable max width and safe-area padding.
class Body extends StatelessWidget {
  final List<Widget> children;
  final EdgeInsets padding;
  final ScrollController? controller;
  const Body({super.key, required this.children, this.padding = const EdgeInsets.fromLTRB(Sp.l, Sp.s, Sp.l, Sp.xxxl), this.controller});
  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(controller: controller, padding: padding, children: children),
          ),
        ),
      );
}

/// Bottom action bar that respects the gesture area.
class BottomBar extends StatelessWidget {
  final List<Widget> children;
  const BottomBar({super.key, required this.children});
  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          color: context.c.bg,
          border: Border(top: BorderSide(color: context.c.border)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Sp.l, Sp.m, Sp.l, Sp.m),
            child: Row(children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) const SizedBox(width: Sp.m),
                Expanded(child: children[i]),
              ]
            ]),
          ),
        ),
      );
}

/// A warning row with icon + text; safety ones end with "ask a technician".
class WarningTile extends StatelessWidget {
  final CheckStatus status;
  final String title;
  final String body;
  final VoidCallback? onHow;
  final Widget? action;
  const WarningTile({super.key, required this.status, required this.title, required this.body, this.onHow, this.action});

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final s = S.of(context);
    // A flat row inside its card (no box-in-a-box): the coloured status
    // pill carries severity, a hairline separates rows.
    return Container(
      padding: const EdgeInsets.only(top: Sp.m, bottom: Sp.s),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.border.withValues(alpha: 0.7))),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          StatusPill(status),
          const SizedBox(width: Sp.s),
          Expanded(child: Text(title, style: context.tt.titleMedium)),
        ]),
        const SizedBox(height: Sp.xs),
        Text(body, style: context.tt.bodyMedium),
        if (onHow != null || action != null)
          Wrap(children: [
            if (onHow != null)
              TextButton(onPressed: onHow, child: Text(s.t('how.link'))),
            if (action != null) action!,
          ]),
      ]),
    );
  }
}
