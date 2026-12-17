import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shams/installer/activation.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shams/installer/buy_code_screen.dart';
import 'package:shams/installer/card_checkout.dart';
import 'package:shams/installer/payment.dart';
import 'package:shams/installer/installer_module.dart';
import 'package:shams/installer/installer_screens.dart';
import 'package:shams/installer/installer_store.dart';
import 'package:shams/installer/report_view.dart';
import 'package:shams/l10n/s.dart';
import 'package:shams/screens/battery_test.dart';
import 'package:shams/screens/quick_start.dart';
import 'package:shams/screens/scan_qr.dart';
import 'package:shams/services/services.dart';
import 'package:shams/state/app_state.dart';
import 'package:shams_engine/shams_engine.dart';

import 'helpers.dart';

/// Codes signed with a throwaway test key by scripts/issue_code.py.
final fx = jsonDecode(File('test/fixtures_activation.json').readAsStringSync()) as Map<String, dynamic>;
String get pub => fx['public_key'] as String;
String get valid => fx['valid'] as String; // expires 2027-12-31
String get expired => fx['expired'] as String; // expired 2026-01-31

String changeOne(String code, int i) => code.substring(0, i) + (code[i] == 'A' ? 'B' : 'A') + code.substring(i + 1);

void main() {
  group('Activation codes (offline Ed25519)', () {
    test('a valid code unlocks installer mode', () async {
      final a = await verifyActivationCode(valid, publicKey: pub);
      expect(a.name, 'Al Noor Solar');
      expect(a.expiredAt(kTestNow), isFalse);
      final ar = await verifyActivationCode(fx['arabic'] as String, publicKey: pub);
      expect(ar.name, 'طاقة النور');
    });

    test('the same code with one character changed is rejected', () async {
      for (final i in [6, 20, valid.length ~/ 2, valid.length - 5]) {
        await expectLater(verifyActivationCode(changeOne(valid, i), publicKey: pub), throwsA(isA<ActivationError>()),
            reason: 'position $i');
      }
      await expectLater(verifyActivationCode('hello', publicKey: pub), throwsA(isA<ActivationError>()));
      await expectLater(verifyActivationCode(valid, publicKey: ''), throwsA(isA<ActivationError>()));
    });

    test('expired code: old records viewable and exportable, new reports blocked', () async {
      final kv = MemoryStore();
      final clock = FixedClock(DateTime(2026, 1, 20));
      final store = InstallerStore(kv, clock, publicKey: pub);
      await store.activate(expired);
      final cu = await store.saveCustomer(
          Customer(id: 'c1', name: 'Ahmed', createdAt: clock.t, system: workedProfile()));
      await store.addReport(cu.id, ReportRecord('handover', clock.t, workedProfile()));
      expect(store.canCreate, isTrue);

      clock.t = kTestNow; // after 2026-01-31
      final again = InstallerStore(kv, clock, publicKey: pub);
      await again.load();
      expect(again.activated, isTrue);
      expect(again.expired, isTrue);
      expect(again.canCreate, isFalse);
      expect(again.customers.single.reports, hasLength(1)); // viewable
      expect(again.exportJson(), contains('Ahmed')); // exportable
      expect(() => again.addReport('c1', ReportRecord('quote', clock.t, workedProfile())),
          throwsA(isA<ExpiredError>()));
      expect(() => again.saveCustomer(Customer(id: 'c2', createdAt: clock.t, system: workedProfile())),
          throwsA(isA<ExpiredError>()));
    });

    test('backup export/import round trip', () async {
      final a = InstallerStore(MemoryStore(), FixedClock(kTestNow), publicKey: pub);
      await a.activate(valid);
      await a.saveCustomer(Customer(id: 'c1', name: 'Ahmed', phone: '0912', createdAt: kTestNow, system: workedProfile()));
      final b = InstallerStore(MemoryStore(), FixedClock(kTestNow), publicKey: pub);
      await b.activate(valid);
      expect(await b.importJson(a.exportJson()), 1);
      expect(b.customers.single.phone, '0912');
    });
  });

  testWidgets('UI: activating marks the phone and blocks sharing; tampered code shows an error', (tester) async {
    final state = await pumpApp(tester, store: storeWith(workedProfile()), installer: DirectInstaller(publicKey: pub));
    await tester.scrollUntilVisible(find.byKey(const Key('installerEntry')), 300,
        scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('installerEntry')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('activationCode')), changeOne(valid, 30));
    await tester.tap(find.byKey(const Key('activate')));
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    expect(find.text('This code was changed or is not genuine.'), findsOneWidget);
    expect(state.installerMode, isFalse);

    await tester.enterText(find.byKey(const Key('activationCode')), valid);
    await tester.tap(find.byKey(const Key('activate')));
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    expect(state.installerMode, isTrue);
    expect(state.settings.installerEverActivated, isTrue);
    expect(find.byType(InstallerHomeScreen), findsOneWidget);
    expect(find.textContaining('Al Noor Solar'), findsWidgets);
    // Sharing can never be turned on now, even back in the family app.
    await state.setInstallerMode(false);
    await state.setSharing(true);
    expect(state.settings.shareEnabled, isFalse);
    expect(state.canShare, isFalse);
    await disposeApp(tester, state);
  });

  testWidgets('The battery one-night test is unavailable in installer mode', (tester) async {
    final st = storeWith(workedProfile());
    final state = await pumpApp(tester, store: st, installer: DirectInstaller(publicKey: pub));
    await tester.runAsync(() => DirectInstaller(publicKey: pub).storeFor(state).activate(valid));
    await state.setInstallerMode(true);
    await tester.pumpAndSettle();
    expect(find.byType(InstallerHomeScreen), findsOneWidget);
    // Even if a route to it existed, the screen refuses.
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(MaterialPageRoute(builder: (_) => const BatteryTestScreen()));
    await tester.pumpAndSettle();
    expect(find.textContaining('installer mode', findRichText: true), findsWidgets);
    expect(find.text('Start the test'), findsNothing);
    await disposeApp(tester, state);
  });

  testWidgets('Handover report for the worked example lists every check; nothing editable', (tester) async {
    final state = await pumpApp(tester, store: storeWith(workedProfile()));
    final store = InstallerStore(MemoryStore(), FixedClock(kTestNow), publicKey: pub);
    await tester.runAsync(() => store.activate(valid));
    final rec = ReportRecord('handover', kTestNow, workedProfile());
    await tester.runAsync(() async {
      await store.saveCustomer(Customer(id: 'c1', createdAt: kTestNow, system: workedProfile()));
      await store.addReport('c1', rec);
    });
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(MaterialPageRoute(builder: (_) => ReportScreen(store: store, record: rec)));
    await tester.pumpAndSettle();
    for (final id in kReportCheckIds) {
      await tester.scrollUntilVisible(find.byKey(Key('check-$id')), 200,
          scrollable: find.byType(Scrollable).last);
      expect(find.byKey(Key('check-$id')), findsOneWidget, reason: id);
    }
    final s = S('en');
    final report = reportFor(state, rec);
    expect(reportLineText(s, report.check('weight')).$2, contains('58.5 Wh per kg'));
    expect(reportLineText(s, report.check('noonPanelCheck')).$2, startsWith('Not checked'));
    expect(reportLineText(s, report.check('labelConsistency')).$2, startsWith('Not checked'));
    expect(reportLineText(s, report.check('overVoltage')).$2, endsWith('Ask a qualified technician.'));
    expect(find.text('Prepared by Al Noor Solar'), findsOneWidget);
    // No UI path edits or removes a check: the report screen has no inputs,
    // switches, checkboxes or dismissibles.
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(Switch), findsNothing);
    expect(find.byType(Checkbox), findsNothing);
    expect(find.byType(Dismissible), findsNothing);
    await disposeApp(tester, state);
  });

  testWidgets('QR round trip: identical Quick Start "entered by your installer", no installer name or ID stored',
      (tester) async {
    // Installer side: the worked example in installer mode.
    final installerSystem = workedProfile().copyWith(name: 'Customer Ahmed');
    final code = encodeSystemQr(installerSystem);

    // Family side: fresh phone, no profile yet.
    final st = englishStore();
    final state = await pumpApp(tester, store: st, now: DateTime(2027, 3, 1, 10));
    expect(find.byType(QuickStartScreen), findsOneWidget);
    expect(find.text("Set up from my installer's QR code"), findsOneWidget);
    final ctx = tester.element(find.byType(QuickStartScreen));
    // ignore: unawaited_futures
    openImportedSystem(ctx, code);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fromInstaller')), findsOneWidget);
    expect(find.textContaining('Entered by your installer: check against the labels'), findsOneWidget);
    // Step 1 shows the area chosen; Next through the steps unchanged.
    await tester.tap(find.text('Omdurman').first);
    await tester.pumpAndSettle();
    for (var i = 0; i < 2; i++) {
      expect(find.byKey(const Key('fromInstaller')), findsOneWidget);
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text("See tonight's plan"));
    await tester.pumpAndSettle();

    final p = state.profile!;
    Map<String, dynamic> core(SystemProfile x) =>
        {for (final k in ['areaId', 'panels', 'battery', 'inverter', 'devices', 'grid']) k: x.toJson()[k]};
    expect(jsonEncode(core(p)), jsonEncode(core(installerSystem)));
    expect(p.importedAt, DateTime(2027, 3, 1, 10));
    // Family database: no installer name, no installer ID, no customer name.
    final all = st.data.values.join('\n');
    expect(all, isNot(contains('Al Noor')));
    expect(all, isNot(contains('a1b2c3d4e5f60718')));
    expect(all, isNot(contains('Customer Ahmed')));
    expect(state.settings.installerEverActivated, isFalse);
    await disposeApp(tester, state);
  });

  testWidgets('A non-Shams QR code is refused', (tester) async {
    final state = await pumpApp(tester);
    final ctx = tester.element(find.byType(QuickStartScreen));
    // ignore: unawaited_futures
    openImportedSystem(ctx, 'https://example.com');
    await tester.pumpAndSettle();
    expect(find.text('This is not a Shams system code.'), findsOneWidget);
    expect(state.profile, isNull);
    await disposeApp(tester, state);
  });

  test('Reminders share the daily limit and come from the ageing model', () async {
    // Covered via engine priority: installerReminder < storm alerts.
    expect(priority(NoteKind.installerReminder), lessThan(priority(NoteKind.stormAlert)));
    final picked = selectNotifications([
      NoteCandidate(NoteKind.installerReminder, DateTime(2026, 12, 4, 9)),
      NoteCandidate(NoteKind.dailyLog, DateTime(2026, 12, 4, 18)),
    ]);
    expect(picked.map((c) => c.kind), [NoteKind.installerReminder]);
  });
  group('Buying a code', () {
    const info = PaymentInfo(
        prices: ['1 year: 60,000 SDG', '6 months: 35,000 SDG'],
        methods: ['Bankak: 1234567'],
        whatsApp: '+249 91 234 5678');

    test('WhatsApp link carries only the report name and plan', () {
      final u = info.whatsAppUri(name: 'Al Noor Solar', plan: '1 year: 60,000 SDG', arabic: false);
      expect(u.host, 'wa.me');
      expect(u.path, '/249912345678');
      expect(u.queryParameters['text'], contains('Name to print on reports: Al Noor Solar'));
      expect(u.queryParameters['text'], contains('Plan: 1 year'));
      expect(const PaymentInfo().configured, isFalse);
    });

    /// Lets the mocked HTTP calls finish. The "waiting" spinner never stops,
    /// so this pumps frames rather than settling.
    Future<void> settle(WidgetTester tester) async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    /// A fake Shams API: plans, then an order that is paid after [paidAfter] polls.
    MockClient api({bool open = true, int paidAfter = 1, String? code, List<http.Request>? log}) {
      var polls = 0;
      return MockClient((r) async {
        log?.add(r);
        if (r.method == 'GET' && r.url.path == '/buy/plans') {
          return http.Response(
              jsonEncode({
                'open': open,
                'reason': open ? null : 'not_configured',
                'plans': open
                    ? [
                        {'id': 'y1', 'label': '1 year', 'days': 365, 'amount': 2500, 'currency': 'usd'}
                      ]
                    : []
              }),
              200);
        }
        if (r.method == 'POST' && r.url.path == '/buy') {
          return http.Response(
              jsonEncode({'order': 'o1', 'token': 'secret', 'url': 'https://checkout.stripe.com/c/pay/cs_test_1'}),
              201);
        }
        if (r.method == 'GET' && r.url.path == '/buy/o1') {
          if (r.headers['x-order-token'] != 'secret') return http.Response('{}', 404);
          polls++;
          return http.Response(
              jsonEncode(polls >= paidAfter
                  ? {'status': 'paid', 'code': code ?? valid, 'expires': '2027-12-31'}
                  : {'status': 'pending'}),
              200);
        }
        return http.Response('{}', 404);
      });
    }

    Future<(AppState, InstallerStore, List<Uri>)> openBuy(WidgetTester tester,
        {required http.Client client, PaymentInfo info = info, Duration pollEvery = const Duration(hours: 1)}) async {
      final installer = DirectInstaller(publicKey: pub);
      final state = await pumpApp(tester, store: storeWith(workedProfile()), installer: installer);
      final store = installer.storeFor(state);
      final opened = <Uri>[];
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      nav.push(MaterialPageRoute(
          builder: (_) => BuyCodeScreen(
                store: store,
                info: info,
                checkout: CardCheckout(base: 'https://api.test', client: client),
                pollEvery: pollEvery,
                open: (u) async {
                  opened.add(u);
                  return true;
                },
              )));
      await settle(tester);
      return (state, store, opened);
    }

    testWidgets('card is the main way: pay, code arrives, installer mode switches on', (tester) async {
      final log = <http.Request>[];
      final (state, store, opened) = await openBuy(tester, client: api(paidAfter: 2, log: log));
      expect(find.text('1 year · 25.00 USD'), findsOneWidget);
      // Bankak is still offered, as the other way.
      expect(find.text('Other way: Bankak or bank transfer'), findsOneWidget);

      await tester.tap(find.byKey(const Key('payCard')));
      await tester.pumpAndSettle();
      expect(find.text('Enter the name to print on your reports.'), findsOneWidget);
      expect(opened, isEmpty);

      await tester.enterText(find.byKey(const Key('payName')), 'Al Noor Solar');
      await tester.tap(find.byKey(const Key('payCard')));
      await settle(tester);
      expect(opened.single.host, 'checkout.stripe.com');
      expect(find.byKey(const Key('cardWaiting')), findsOneWidget);
      // Only the plan and the report name go to the API.
      final buy = log.firstWhere((r) => r.method == 'POST');
      expect(jsonDecode(buy.body), {'plan': 'y1', 'name': 'Al Noor Solar'});
      expect(await store.kv.read('installer.pendingOrder'), isNotNull);

      // First poll: still pending; second: paid.
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.byKey(const Key('cardCheck')));
        await settle(tester);
      }
      await tester.pumpAndSettle();
      expect(store.activated, isTrue);
      expect(store.activation!.name, 'Al Noor Solar');
      expect(state.installerMode, isTrue);
      expect(await store.kv.read('installer.pendingOrder'), isNull);
      expect(state.settings.shareEnabled, isFalse);
      await disposeApp(tester, state);
    });

    testWidgets('after paying, the app checks by itself', (tester) async {
      final (state, store, _) =
          await openBuy(tester, client: api(paidAfter: 3), pollEvery: const Duration(seconds: 2));
      await tester.enterText(find.byKey(const Key('payName')), 'Al Noor Solar');
      await tester.tap(find.byKey(const Key('payCard')));
      for (var i = 0; i < 4 && !store.activated; i++) {
        await settle(tester);
        await tester.pump(const Duration(seconds: 2));
      }
      await settle(tester);
      expect(store.activated, isTrue);
      expect(state.installerMode, isTrue);
      await tester.pumpAndSettle();
      await disposeApp(tester, state);
    });

    testWidgets('an order in progress survives closing the screen', (tester) async {
      final (state, store, _) = await openBuy(tester, client: api(paidAfter: 99));
      await tester.enterText(find.byKey(const Key('payName')), 'Al Noor Solar');
      await tester.tap(find.byKey(const Key('payCard')));
      await settle(tester);
      final pending = await CardCheckout.loadPending(store.kv, kTestNow);
      expect(pending!.order, 'o1');
      // Two days later the order is forgotten (Stripe pages expire after 24 h).
      expect(await CardCheckout.loadPending(store.kv, kTestNow.add(const Duration(days: 3))), isNull);
      await disposeApp(tester, state);
    });

    testWidgets('API asleep or card not open: Bankak and WhatsApp still work', (tester) async {
      final down = MockClient((_) async => throw const SocketException('offline'));
      final (state, _, opened) = await openBuy(tester, client: down);
      expect(find.byKey(const Key('cardUnavailable')), findsOneWidget);
      expect(find.byKey(const Key('payCard')), findsNothing);
      expect(find.text('Bankak: 1234567'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('payName')), 'Al Noor Solar');
      await tester.scrollUntilVisible(find.byKey(const Key('sendReceipt')), 200,
          scrollable: find.byType(Scrollable).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sendReceipt')));
      await tester.pumpAndSettle();
      expect(opened.single.path, '/249912345678');
      await disposeApp(tester, state);
    });

    testWidgets('nothing set up at all → explains', (tester) async {
      final (state, _, _) = await openBuy(tester, client: api(open: false), info: const PaymentInfo());
      expect(find.text('Card payment is not open yet. Use the other way below.'), findsOneWidget);
      expect(find.textContaining('Payment details are not set'), findsOneWidget);
      await disposeApp(tester, state);
    });

    testWidgets('a code this build cannot check is shown, not lost', (tester) async {
      final (state, store, _) = await openBuy(tester, client: api(code: changeOne(valid, 30)));
      await tester.enterText(find.byKey(const Key('payName')), 'Al Noor Solar');
      await tester.tap(find.byKey(const Key('payCard')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('cardCheck')));
      await settle(tester);
      expect(store.activated, isFalse);
      expect(find.textContaining('could not check the code'), findsOneWidget);
      await disposeApp(tester, state);
    });
  });
}
