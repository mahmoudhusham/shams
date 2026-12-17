/// How an installer pays for a code. Payment happens outside the app (no
/// in-app billing, so this exists only in the `direct` build): the installer
/// pays by bank transfer or mobile money, sends the receipt on WhatsApp, and
/// receives a code made with `scripts/issue_code.py`.
///
/// Details are set at build time from GitHub Actions variables, so nothing
/// personal is hard-coded in the repository:
///   SHAMS_PAY_PRICES    e.g. "1 year: 60,000 SDG|6 months: 35,000 SDG"
///   SHAMS_PAY_METHODS   e.g. "Bankak (Bank of Khartoum): 1234567, Mahmoud …|…"
///   SHAMS_PAY_WHATSAPP  e.g. "+249912345678"
const _prices = String.fromEnvironment('SHAMS_PAY_PRICES');
const _methods = String.fromEnvironment('SHAMS_PAY_METHODS');
const _whatsApp = String.fromEnvironment('SHAMS_PAY_WHATSAPP');

List<String> _split(String s) => [for (final x in s.split('|')) if (x.trim().isNotEmpty) x.trim()];

class PaymentInfo {
  final List<String> prices;
  final List<String> methods;

  /// International format, digits only after normalising (wa.me needs that).
  final String whatsApp;
  const PaymentInfo({this.prices = const [], this.methods = const [], this.whatsApp = ''});

  factory PaymentInfo.fromBuild() =>
      PaymentInfo(prices: _split(_prices), methods: _split(_methods), whatsApp: _whatsApp);

  bool get configured => methods.isNotEmpty && whatsAppDigits.isNotEmpty;

  String get whatsAppDigits => whatsApp.replaceAll(RegExp(r'[^0-9]'), '');

  /// The message the installer sends with the receipt. Only what is needed
  /// to make the code: the name to print on reports and the chosen plan.
  String message({required String name, String? plan, required bool arabic}) => arabic
      ? 'السلام عليكم، دفعت لكود وضع الفني في شمس.\n'
          'الاسم البيتكتب في التقارير: $name\n'
          '${plan == null ? '' : 'المدة: $plan\n'}'
          'الإيصال مرفق.'
      : 'Hello, I paid for a Shams installer code.\n'
          'Name to print on reports: $name\n'
          '${plan == null ? '' : 'Plan: $plan\n'}'
          'Receipt attached.';

  Uri whatsAppUri({required String name, String? plan, required bool arabic}) => Uri.https(
      'wa.me', '/$whatsAppDigits', {'text': message(name: name, plan: plan, arabic: arabic)});
}
