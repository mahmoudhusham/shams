import 'dart:convert';

import 'package:http/http.dart' as http;

import '../services/platform.dart' show kApiBase;
import '../services/services.dart';

/// Card payment for an installer code (direct build only), through the Shams
/// API and Polar (merchant of record, hosted checkout). Card details are
/// typed on Polar's own page, never in Shams. The app sends only the plan and the name to print on reports.
///
/// The API sleeps on Render's free tier and can take about a minute to wake,
/// so callers show "connecting…" and never block anything else on it.
class CardPlan {
  final String id;
  final String label;
  final int days;
  final int amount; // smallest currency unit
  final String currency;
  const CardPlan(this.id, this.label, this.days, this.amount, this.currency);

  factory CardPlan.fromJson(Map<String, dynamic> j) => CardPlan(j['id'] as String, j['label'] as String,
      (j['days'] as num).toInt(), (j['amount'] as num).toInt(), j['currency'] as String);

  String get price {
    final major = amount ~/ 100, minor = amount % 100;
    return '$major.${minor.toString().padLeft(2, '0')} ${currency.toUpperCase()}';
  }
}

class CardShop {
  final bool open;
  final String? reason;
  final List<CardPlan> plans;
  const CardShop(this.open, this.reason, this.plans);
}

/// An order waiting for payment. Kept on the phone so it can be picked up
/// again after the app was closed while the installer paid.
class PendingOrder {
  final String order;
  final String token;
  final String url;
  final DateTime createdAt;
  const PendingOrder(this.order, this.token, this.url, this.createdAt);

  Map<String, dynamic> toJson() =>
      {'order': order, 'token': token, 'url': url, 'createdAt': createdAt.toIso8601String()};
  factory PendingOrder.fromJson(Map<String, dynamic> j) => PendingOrder(
      j['order'] as String, j['token'] as String, j['url'] as String, DateTime.parse(j['createdAt'] as String));
}

class OrderStatus {
  final bool paid;
  final String? code;
  const OrderStatus(this.paid, this.code);
}

class CardCheckout {
  final String base;
  final http.Client client;
  final Duration timeout;
  CardCheckout({this.base = kApiBase, http.Client? client, this.timeout = const Duration(seconds: 75)})
      : client = client ?? http.Client();

  static const _pendingKey = 'installer.pendingOrder';

  /// Checkout sessions expire; orders older than this are dropped.
  static const pendingLife = Duration(hours: 48);

  Future<CardShop> shop() async {
    final r = await client.get(Uri.parse('$base/buy/plans')).timeout(timeout);
    if (r.statusCode != 200) throw http.ClientException('HTTP ${r.statusCode}');
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    return CardShop(j['open'] == true, j['reason'] as String?,
        [for (final p in (j['plans'] as List? ?? [])) CardPlan.fromJson(Map<String, dynamic>.from(p as Map))]);
  }

  Future<PendingOrder> start(String planId, String name, DateTime now) async {
    final r = await client
        .post(Uri.parse('$base/buy'),
            headers: {'content-type': 'application/json'}, body: jsonEncode({'plan': planId, 'name': name}))
        .timeout(timeout);
    if (r.statusCode != 201) throw http.ClientException('HTTP ${r.statusCode}');
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    return PendingOrder(j['order'] as String, j['token'] as String, j['url'] as String, now);
  }

  Future<OrderStatus> status(PendingOrder o) async {
    final r = await client
        .get(Uri.parse('$base/buy/${o.order}'), headers: {'x-order-token': o.token}).timeout(timeout);
    if (r.statusCode != 200) throw http.ClientException('HTTP ${r.statusCode}');
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    return OrderStatus(j['status'] == 'paid', j['code'] as String?);
  }

  static Future<PendingOrder?> loadPending(KeyValueStore kv, DateTime now) async {
    final s = await kv.read(_pendingKey);
    if (s == null) return null;
    try {
      final o = PendingOrder.fromJson(Map<String, dynamic>.from(jsonDecode(s) as Map));
      if (now.difference(o.createdAt) > pendingLife) {
        await kv.remove(_pendingKey);
        return null;
      }
      return o;
    } catch (_) {
      await kv.remove(_pendingKey);
      return null;
    }
  }

  static Future<void> savePending(KeyValueStore kv, PendingOrder o) => kv.write(_pendingKey, jsonEncode(o.toJson()));
  static Future<void> clearPending(KeyValueStore kv) => kv.remove(_pendingKey);
}
