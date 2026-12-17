import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/s.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'payment.dart';

/// "Buy an installer code": prices, how to pay, and a WhatsApp message with
/// the receipt. Payment is outside the app (direct build only).
class BuyCodeScreen extends StatefulWidget {
  final PaymentInfo info;

  /// Opens the WhatsApp link; replaced in tests.
  final Future<bool> Function(Uri uri) open;
  BuyCodeScreen({super.key, PaymentInfo? info, Future<bool> Function(Uri)? open})
      : info = info ?? PaymentInfo.fromBuild(),
        open = open ?? ((u) => launchUrl(u, mode: LaunchMode.externalApplication));

  @override
  State<BuyCodeScreen> createState() => _BuyCodeScreenState();
}

class _BuyCodeScreenState extends State<BuyCodeScreen> {
  final name = TextEditingController();
  String? plan;
  String? nameError;

  @override
  void initState() {
    super.initState();
    if (widget.info.prices.isNotEmpty) plan = widget.info.prices.first;
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    final info = widget.info;
    if (!info.configured) {
      return Scaffold(
        appBar: AppBar(title: Text(s.t('pay.title'))),
        body: Body(children: [Text(s.t('pay.notSet'), style: context.tt.bodyLarge)]),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(s.t('pay.title'))),
      body: Body(children: [
        Text(s.t('pay.intro'), style: context.tt.bodyLarge),
        const SizedBox(height: Sp.m),
        for (final k in ['pay.step1', 'pay.step2', 'pay.step3'])
          Padding(padding: const EdgeInsets.only(bottom: Sp.xs), child: Text(s.t(k))),
        if (info.prices.isNotEmpty) ...[
          SectionTitle(s.t('pay.prices')),
          ChoiceChips<String>(
            values: info.prices,
            selected: plan,
            unknown: false,
            label: (v) => v,
            onSelected: (v) => setState(() => plan = v),
          ),
        ],
        SectionTitle(s.t('pay.how')),
        for (final m in info.methods)
          Card(
            child: ListTile(
              title: SelectableText(m),
              trailing: IconButton(
                tooltip: s.t('pay.copy'),
                icon: const Icon(Icons.copy_rounded),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: m));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.t('pay.copied'))));
                  }
                },
              ),
            ),
          ),
        const SizedBox(height: Sp.l),
        TextField(
          key: const Key('payName'),
          controller: name,
          maxLength: 60,
          decoration: InputDecoration(labelText: s.t('pay.name'), errorText: nameError),
        ),
        Text(info.whatsApp, style: context.tt.bodySmall?.copyWith(color: c.textMuted)),
      ]),
      bottomNavigationBar: BottomBar(children: [
        FilledButton.icon(
          key: const Key('sendReceipt'),
          icon: const Icon(Icons.chat_rounded),
          label: Text(s.t('pay.send')),
          onPressed: () async {
            final n = name.text.trim();
            if (n.isEmpty) {
              setState(() => nameError = s.t('pay.nameNeeded'));
              return;
            }
            setState(() => nameError = null);
            var ok = false;
            try {
              ok = await widget.open(info.whatsAppUri(name: n, plan: plan, arabic: s.ar));
            } catch (_) {}
            if (!ok && context.mounted) {
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text(s.t('pay.noWhatsApp', {'n': info.whatsApp}))));
            }
          },
        ),
      ]),
    );
  }
}
