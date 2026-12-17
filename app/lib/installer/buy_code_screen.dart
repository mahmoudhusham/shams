import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/s.dart';
import '../state/scope.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'activation.dart';
import 'card_checkout.dart';
import 'installer_store.dart';
import 'payment.dart';

/// "Buy an installer code" (direct build only).
///
/// Main way: pay by card on Stripe's hosted page; the code arrives by itself
/// and installer mode switches on. Other way: Bankak or bank transfer, then
/// the receipt on WhatsApp, and the code comes back by hand.
class BuyCodeScreen extends StatefulWidget {
  final InstallerStore store;
  final PaymentInfo info;
  final CardCheckout checkout;

  /// Opens a link (payment page, WhatsApp); replaced in tests.
  final Future<bool> Function(Uri uri) open;

  /// How often to ask whether the card payment arrived.
  final Duration pollEvery;

  BuyCodeScreen({
    super.key,
    required this.store,
    PaymentInfo? info,
    CardCheckout? checkout,
    Future<bool> Function(Uri)? open,
    this.pollEvery = const Duration(seconds: 4),
  })  : info = info ?? PaymentInfo.fromBuild(),
        checkout = checkout ?? CardCheckout(),
        open = open ?? ((u) => launchUrl(u, mode: LaunchMode.externalApplication));

  @override
  State<BuyCodeScreen> createState() => _BuyCodeScreenState();
}

enum _Card { connecting, open, closed, unreachable }

class _BuyCodeScreenState extends State<BuyCodeScreen> with WidgetsBindingObserver {
  final name = TextEditingController();
  String? nameError;

  _Card card = _Card.connecting;
  List<CardPlan> cardPlans = [];
  CardPlan? cardPlan;
  PendingOrder? pending;
  bool starting = false;
  bool checking = false;
  Timer? poll;

  String? manualPlan;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.info.prices.isNotEmpty) manualPlan = widget.info.prices.first;
    _init();
  }

  Future<void> _init() async {
    final p = await CardCheckout.loadPending(widget.store.kv, widget.store.clock.now());
    if (!mounted) return;
    if (p != null) {
      setState(() => pending = p);
      _startPolling();
    }
    await _loadShop();
  }

  Future<void> _loadShop() async {
    setState(() => card = _Card.connecting);
    try {
      final shop = await widget.checkout.shop();
      if (!mounted) return;
      setState(() {
        cardPlans = shop.plans;
        cardPlan = shop.plans.isEmpty ? null : shop.plans.first;
        card = shop.open && shop.plans.isNotEmpty ? _Card.open : _Card.closed;
      });
    } catch (_) {
      if (mounted) setState(() => card = _Card.unreachable);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from the payment page: check at once.
    if (state == AppLifecycleState.resumed && pending != null) _check();
  }

  @override
  void dispose() {
    poll?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    name.dispose();
    super.dispose();
  }

  void _startPolling() {
    poll?.cancel();
    poll = Timer.periodic(widget.pollEvery, (_) => _check());
  }

  String? _validName(S s) {
    final n = name.text.trim();
    setState(() => nameError = n.isEmpty ? s.t('pay.nameNeeded') : null);
    return n.isEmpty ? null : n;
  }

  Future<void> _payByCard(S s) async {
    final n = _validName(s);
    final plan = cardPlan;
    if (n == null || plan == null) return;
    setState(() => starting = true);
    try {
      final o = await widget.checkout.start(plan.id, n, widget.store.clock.now());
      await CardCheckout.savePending(widget.store.kv, o);
      if (!mounted) return;
      setState(() => pending = o);
      _startPolling();
      await widget.open(Uri.parse(o.url));
    } catch (_) {
      if (mounted) _snack(s.t('pay.card.failed'));
    } finally {
      if (mounted) setState(() => starting = false);
    }
  }

  Future<void> _check({bool byHand = false}) async {
    final o = pending;
    if (o == null || checking) return;
    checking = true;
    if (byHand) setState(() {});
    try {
      final st = await widget.checkout.status(o);
      if (st.paid && st.code != null) await _activate(st.code!);
    } catch (_) {
      // Offline or API asleep: keep the order and try again later.
    } finally {
      checking = false;
      if (byHand && mounted) setState(() {});
    }
  }

  Future<void> _activate(String code) async {
    final s = S.of(context);
    final app = context.appRead;
    poll?.cancel();
    try {
      final a = await widget.store.activate(code);
      await CardCheckout.clearPending(widget.store.kv);
      await app.setInstallerMode(true);
      if (!mounted) return;
      _snack(s.t('inst.activated', {'name': a.name, 'date': s.date(a.expires)}));
      Navigator.of(context).popUntil((r) => r.isFirst);
    } on ActivationError {
      // Signed with a different key than this build expects: show the code
      // so the installer can send it to support, and keep it.
      if (!mounted) return;
      setState(() => pending = null);
      await CardCheckout.clearPending(widget.store.kv);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          content: SelectableText('${s.t('pay.card.keyMismatch')}\n\n$code'),
          actions: [
            TextButton(onPressed: () => Clipboard.setData(ClipboardData(text: code)), child: Text(s.t('pay.copy'))),
          ],
        ),
      );
    }
  }

  void _snack(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.c;
    final info = widget.info;
    final manual = info.configured;
    final cardUsable = card == _Card.open || pending != null;

    return Scaffold(
      appBar: AppBar(title: Text(s.t('pay.title'))),
      body: Body(children: [
        Text(s.t('pay.intro'), style: context.tt.bodyLarge),
        const SizedBox(height: Sp.m),
        TextField(
          key: const Key('payName'),
          controller: name,
          maxLength: 60,
          decoration: InputDecoration(labelText: s.t('pay.name'), errorText: nameError),
        ),

        // ------------------------------------------------ card (main way)
        SectionTitle(s.t('pay.card.title')),
        if (pending != null) ...[
          Row(children: [
            const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: Sp.m),
            Expanded(child: Text(s.t('pay.card.waiting'), key: const Key('cardWaiting'))),
          ]),
          const SizedBox(height: Sp.s),
          Wrap(spacing: Sp.s, children: [
            OutlinedButton(
              key: const Key('cardCheck'),
              onPressed: checking ? null : () => _check(byHand: true),
              child: Text(s.t('pay.card.check')),
            ),
            TextButton(
              onPressed: () => widget.open(Uri.parse(pending!.url)),
              child: Text(s.t('pay.card.reopen')),
            ),
          ]),
        ] else
          switch (card) {
            _Card.connecting => Row(children: [
                const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: Sp.m),
                Expanded(child: Text(s.t('pay.card.connecting'))),
              ]),
            _Card.open => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(s.t('pay.card.intro')),
                const SizedBox(height: Sp.s),
                ChoiceChips<CardPlan>(
                  values: cardPlans,
                  selected: cardPlan,
                  unknown: false,
                  label: (p) => '${p.label} · ${p.price}',
                  onSelected: (p) => setState(() => cardPlan = p),
                ),
                const SizedBox(height: Sp.s),
                FilledButton.icon(
                  key: const Key('payCard'),
                  icon: starting
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.credit_card_rounded),
                  label: Text(s.t('pay.card.pay')),
                  onPressed: starting ? null : () => _payByCard(s),
                ),
              ]),
            _Card.closed || _Card.unreachable => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.t(card == _Card.closed ? 'pay.card.closed' : 'pay.card.offline'),
                    key: const Key('cardUnavailable'), style: TextStyle(color: c.textMuted)),
                TextButton(onPressed: _loadShop, child: Text(s.t('pay.card.retry'))),
              ]),
          },

        // ------------------------------------- Bankak / bank transfer
        if (manual) ...[
          SectionTitle(s.t(cardUsable ? 'pay.other' : 'pay.how')),
          for (final k in ['pay.step1', 'pay.step2', 'pay.step3'])
            Padding(padding: const EdgeInsets.only(bottom: Sp.xs), child: Text(s.t(k))),
          if (info.prices.isNotEmpty)
            ChoiceChips<String>(
              values: info.prices,
              selected: manualPlan,
              unknown: false,
              label: (v) => v,
              onSelected: (v) => setState(() => manualPlan = v),
            ),
          for (final m in info.methods)
            Card(
              child: ListTile(
                title: SelectableText(m),
                trailing: IconButton(
                  tooltip: s.t('pay.copy'),
                  icon: const Icon(Icons.copy_rounded),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: m));
                    if (context.mounted) _snack(s.t('pay.copied'));
                  },
                ),
              ),
            ),
          const SizedBox(height: Sp.s),
          OutlinedButton.icon(
            key: const Key('sendReceipt'),
            icon: const Icon(Icons.chat_rounded),
            label: Text(s.t('pay.send')),
            onPressed: () async {
              final n = _validName(s);
              if (n == null) return;
              var ok = false;
              try {
                ok = await widget.open(info.whatsAppUri(name: n, plan: manualPlan, arabic: s.ar));
              } catch (_) {}
              if (!ok && context.mounted) _snack(s.t('pay.noWhatsApp', {'n': info.whatsApp}));
            },
          ),
          Text(info.whatsApp, style: context.tt.bodySmall?.copyWith(color: c.textMuted)),
        ] else if (!cardUsable && card != _Card.connecting) ...[
          const SizedBox(height: Sp.m),
          Text(s.t('pay.notSet'), style: context.tt.bodyLarge),
        ],
      ]),
    );
  }
}
