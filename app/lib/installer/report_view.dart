import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shams_engine/shams_engine.dart';

import '../l10n/s.dart';
import '../l10n/strings_en.dart';
import '../state/app_state.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'installer_store.dart';

const _safetyIds = {'overVoltage', 'overload', 'surge', 'bankMismatch', 'chargeCurrent', 'mixedBattery'};

/// Title and body of a report line. The wording is fixed by the app.
(String, String) reportLineText(S s, ReportCheck c) {
  final title = _safetyIds.contains(c.id) ? s.t('safety.${c.id}') : s.t('rep.${c.id}');
  if (c.status == CheckStatus.notChecked) {
    final missing = c.missing.map(s.explainLabel).join(s.ar ? '، ' : ', ');
    return (title, s.t('safety.notChecked', {'missing': missing.isEmpty ? '—' : missing}));
  }
  final v = c.detail?.value;
  final ok = c.status == CheckStatus.ok;
  final body = switch (c.id) {
    'labelConsistency' => s.t(ok ? 'rep.labelConsistency.ok' : 'rep.labelConsistency.warning'),
    'weight' => s.t(ok ? 'weight.okBody' : 'weight.tooLightBody', {'whkg': s.n(v ?? 0, 1)}),
    'sizingPanels' => s.t(ok ? 'rep.sizingPanels.ok' : 'rep.sizingPanels.warning', {'v': s.n(v ?? 0, 2)}),
    'sizingBattery' => s.t(ok ? 'rep.sizingBattery.ok' : 'rep.sizingBattery.warning', {'v': s.n(v ?? 0)}),
    'noonPanelCheck' =>
      s.t(ok ? 'rep.noonPanelCheck.ok' : 'rep.noonPanelCheck.warning', {'v': s.n((v ?? 0) * 100)}),
    _ when ok => s.t('safety.${c.id}.ok'),
    _ => () {
        var key = 'safety.${c.id}.${c.status.name}';
        if (!kEn.containsKey(key)) key = 'safety.${c.id}.warning';
        return '${s.t(key, {'v': s.n(v ?? 0)})} ${s.t('askTech')}';
      }(),
  };
  return (title, body);
}

String systemLine(S s, SystemReport r) {
  final p = r.system;
  final g = p.panels.isEmpty ? null : p.panels.first;
  final b = p.battery;
  final bank = r.sys.bankV > 0 && r.sys.bankAh > 0
      ? '${s.n(r.sys.bankV)} V ${s.n(r.sys.bankAh)} Ah'
      : s.t('dontKnow');
  return s.t('rep.systemLine', {
    'panels': p.panels.fold<int>(0, (a, e) => a + e.count),
    'w': g?.pmaxW == null ? '?' : s.n(g!.pmaxW!),
    'kwp': s.n(r.sys.kWp, 2),
    'bank': '$bank (${s.enumLabel(b.chemistry)})',
    'inv': p.inverter.ratedW == null ? s.t('dontKnow') : '${s.n(p.inverter.ratedW!)} W',
  });
}

/// Report as shown on screen and captured as an image. No edit controls.
class ReportView extends StatelessWidget {
  final SystemReport report;
  final String kind; // quote | handover
  final String installerName;
  final Uint8List? logo;
  final String? qr;
  const ReportView(
      {super.key, required this.report, required this.kind, required this.installerName, this.logo, this.qr});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(Sp.l),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            if (logo != null)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: Sp.m),
                child: Image.memory(logo!, width: 56, height: 56, fit: BoxFit.contain),
              ),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.t(kind == 'quote' ? 'inst.quote' : 'inst.handover'), style: context.tt.titleLarge),
                Text(s.t('rep.by', {'name': installerName})),
                Text(s.t('rep.date', {'date': s.date(report.createdAt)}),
                    style: context.tt.bodySmall?.copyWith(color: c.textMuted)),
              ]),
            ),
          ]),
          const Divider(height: Sp.xl),
          Text(s.t('rep.system'), style: context.tt.titleMedium),
          Text(systemLine(s, report)),
          const SizedBox(height: Sp.m),
          Text(s.t('rep.checks'), style: context.tt.titleMedium),
          for (final ch in report.checks)
            Builder(builder: (context) {
              final (title, body) = reportLineText(s, ch);
              return WarningTile(
                key: Key('check-${ch.id}'),
                status: ch.status,
                title: title,
                body: body,
                onHow: ch.detail == null || ch.detail!.lines.isEmpty ? null : () => showHow(context, title, ch.detail!),
              );
            }),
          if (qr != null) ...[
            const SizedBox(height: Sp.m),
            Center(child: QrImageView(data: qr!, size: 180, backgroundColor: Colors.white)),
            Text(s.t('inst.qrBody'), textAlign: TextAlign.center, style: context.tt.bodySmall),
          ],
          const SizedBox(height: Sp.m),
          Text(s.t('rep.footer'), style: context.tt.bodySmall?.copyWith(color: c.textMuted)),
        ]),
      ),
    );
  }
}

String _statusText(S s, CheckStatus st) => s.t('status.${st.name}');

/// The same report as a PDF (Arabic-capable font, RTL in Arabic).
Future<Uint8List> reportPdf(
    {required S s,
    required SystemReport report,
    required String kind,
    required String installerName,
    Uint8List? logo,
    String? qr}) async {
  // Arabic text needs an Arabic font. Android ships Noto Naskh Arabic, so
  // the APK does not have to carry one.
  pw.Font? font;
  for (final path in const [
    '/system/fonts/NotoNaskhArabicUI-Regular.ttf',
    '/system/fonts/NotoNaskhArabic-Regular.ttf',
    '/system/fonts/NotoSansArabic-Regular.ttf',
  ]) {
    try {
      final f = File(path);
      if (f.existsSync()) {
        font = pw.Font.ttf(ByteData.sublistView(await f.readAsBytes()));
        break;
      }
    } catch (_) {}
  }
  final dir = s.ar ? pw.TextDirection.rtl : pw.TextDirection.ltr;
  final theme = font == null ? null : pw.ThemeData.withFont(base: font, bold: font);
  final doc = pw.Document(theme: theme);
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    textDirection: dir,
    build: (ctx) => [
      pw.Row(children: [
        if (logo != null) pw.Container(width: 60, height: 60, child: pw.Image(pw.MemoryImage(logo))),
        pw.SizedBox(width: 12),
        pw.Expanded(
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text(s.t(kind == 'quote' ? 'inst.quote' : 'inst.handover'), style: const pw.TextStyle(fontSize: 18)),
          pw.Text(s.t('rep.by', {'name': installerName})),
          pw.Text(s.t('rep.date', {'date': s.date(report.createdAt)})),
        ])),
      ]),
      pw.Divider(),
      pw.Text(s.t('rep.system'), style: const pw.TextStyle(fontSize: 14)),
      pw.Text(systemLine(s, report)),
      pw.SizedBox(height: 10),
      pw.Text(s.t('rep.checks'), style: const pw.TextStyle(fontSize: 14)),
      for (final ch in report.checks)
        () {
          final (title, body) = reportLineText(s, ch);
          return pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 4),
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text('$title — ${_statusText(s, ch.status)}', style: const pw.TextStyle(fontSize: 12)),
              pw.Text(body, style: const pw.TextStyle(fontSize: 10)),
            ]),
          );
        }(),
      if (qr != null) ...[
        pw.SizedBox(height: 10),
        pw.Center(child: pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: qr, width: 160, height: 160)),
        pw.Text(s.t('inst.qrBody')),
      ],
      pw.SizedBox(height: 10),
      pw.Text(s.t('rep.footer'), style: const pw.TextStyle(fontSize: 9)),
    ],
  ));
  return doc.save();
}

/// Builds the engine report for a stored record (checks recomputed, never
/// stored, so nobody can edit a verdict).
SystemReport reportFor(AppState app, ReportRecord rec) {
  final p = rec.system;
  final area = app.data.area(p.areaId);
  final clim = app.data.climatology[p.areaId] ?? fallbackClimatology(area?.lat ?? 15.6, area?.lon ?? 32.5);
  PanelCheckResult? noon;
  if (rec.noonActualW != null && rec.noonGti != null && rec.noonAt != null) {
    noon = noonPanelCheck(
        sys: resolve(p, c: app.settings.constants, now: rec.noonAt),
        actualW: rec.noonActualW!,
        gti: rec.noonGti!,
        airC: rec.noonAirC ?? 30,
        at: rec.noonAt!,
        gtiIncludesFacing: true);
  }
  return buildSystemReport(
      profile: p, climatology: clim, now: rec.createdAt, noonCheck: noon, chemistry: app.data.chemistry, c: app.settings.constants);
}
