import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shams_engine/shams_engine.dart';

import '../services/services.dart';
import 'activation.dart';

/// A report kept on the installer's phone: a snapshot of the system, the
/// noon check if one was done, and when. The checks are rebuilt by the
/// engine from the snapshot, so verdicts can never be edited.
class ReportRecord {
  final String kind; // quote | handover
  final DateTime createdAt;
  final SystemProfile system;
  final double? noonActualW;
  final DateTime? noonAt;
  final double? noonGti, noonAirC;
  const ReportRecord(this.kind, this.createdAt, this.system,
      {this.noonActualW, this.noonAt, this.noonGti, this.noonAirC});

  Map<String, dynamic> toJson() => {
        'kind': kind,
        'createdAt': createdAt.toIso8601String(),
        'system': system.toJson(),
        'noonActualW': noonActualW,
        'noonAt': noonAt?.toIso8601String(),
        'noonGti': noonGti,
        'noonAirC': noonAirC,
      };
  factory ReportRecord.fromJson(Map<String, dynamic> j) => ReportRecord(
        j['kind'] as String,
        DateTime.parse(j['createdAt'] as String),
        SystemProfile.fromJson(Map<String, dynamic>.from(j['system'] as Map)),
        noonActualW: (j['noonActualW'] as num?)?.toDouble(),
        noonAt: j['noonAt'] == null ? null : DateTime.parse(j['noonAt'] as String),
        noonGti: (j['noonGti'] as num?)?.toDouble(),
        noonAirC: (j['noonAirC'] as num?)?.toDouble(),
      );
}

/// Customer list: only on the installer's phone (name and phone optional),
/// never uploaded. Backup = export/import a file.
class Customer {
  final String id;
  final String? name;
  final String? phone;
  final DateTime createdAt;
  final SystemProfile system;
  final List<ReportRecord> reports;
  const Customer(
      {required this.id, this.name, this.phone, required this.createdAt, required this.system, this.reports = const []});

  Customer copyWith({String? name, String? phone, SystemProfile? system, List<ReportRecord>? reports}) => Customer(
      id: id,
      name: name ?? this.name,
      phone: phone ?? this.phone,
      createdAt: createdAt,
      system: system ?? this.system,
      reports: reports ?? this.reports);

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'phone': phone,
        'createdAt': createdAt.toIso8601String(),
        'system': system.toJson(),
        'reports': [for (final r in reports) r.toJson()],
      };
  factory Customer.fromJson(Map<String, dynamic> j) => Customer(
        id: j['id'] as String,
        name: j['name'] as String?,
        phone: j['phone'] as String?,
        createdAt: DateTime.parse(j['createdAt'] as String),
        system: SystemProfile.fromJson(Map<String, dynamic>.from(j['system'] as Map)),
        reports: [for (final r in (j['reports'] as List? ?? [])) ReportRecord.fromJson(Map<String, dynamic>.from(r as Map))],
      );
}

class ExpiredError implements Exception {
  const ExpiredError();
}

class InstallerStore extends ChangeNotifier {
  final KeyValueStore kv;
  final Clock clock;
  final String publicKey;
  InstallerStore(this.kv, this.clock, {this.publicKey = kInstallerPublicKey});

  Activation? activation;
  Uint8List? logo;
  List<Customer> customers = [];
  bool loaded = false;

  bool get activated => activation != null;
  bool get expired => activation == null || activation!.expiredAt(clock.now());

  /// After expiry installer mode is read-only: view and export, no new reports.
  bool get canCreate => activated && !expired;

  Future<void> load() async {
    if (loaded) return;
    final code = await kv.read('installer.activation');
    if (code != null) {
      try {
        activation = await verifyActivationCode(code, publicKey: publicKey);
      } catch (_) {
        activation = null;
      }
    }
    final l = await kv.read('installer.logo');
    if (l != null) logo = base64Decode(l);
    final c = await kv.read('installer.customers');
    if (c != null) {
      customers = [for (final e in jsonDecode(c) as List) Customer.fromJson(Map<String, dynamic>.from(e as Map))];
    }
    loaded = true;
    notifyListeners();
  }

  /// Throws [ActivationError] for a tampered or malformed code.
  Future<Activation> activate(String code) async {
    final a = await verifyActivationCode(code, publicKey: publicKey);
    activation = a;
    await kv.write('installer.activation', a.code);
    notifyListeners();
    return a;
  }

  Future<void> setLogo(Uint8List? bytes) async {
    logo = bytes;
    if (bytes == null) {
      await kv.remove('installer.logo');
    } else {
      await kv.write('installer.logo', base64Encode(bytes));
    }
    notifyListeners();
  }

  Future<void> _save() async {
    await kv.write('installer.customers', jsonEncode([for (final c in customers) c.toJson()]));
    notifyListeners();
  }

  Future<Customer> saveCustomer(Customer c) async {
    if (!canCreate) throw const ExpiredError();
    final i = customers.indexWhere((e) => e.id == c.id);
    customers = [...customers];
    if (i >= 0) {
      customers[i] = c;
    } else {
      customers.add(c);
    }
    await _save();
    return c;
  }

  Future<void> deleteCustomer(String id) async {
    customers = customers.where((c) => c.id != id).toList();
    await _save();
  }

  /// New report (blocked after expiry).
  Future<ReportRecord> addReport(String customerId, ReportRecord r) async {
    if (!canCreate) throw const ExpiredError();
    final c = customers.firstWhere((c) => c.id == customerId);
    await saveCustomer(c.copyWith(reports: [...c.reports, r]));
    return r;
  }

  /// Backup file (works after expiry too).
  String exportJson() => const JsonEncoder.withIndent(' ').convert({
        'format': 'shams-installer-backup',
        'version': 1,
        'exportedAt': clock.now().toIso8601String(),
        'customers': [for (final c in customers) c.toJson()],
      });

  /// Merge a backup file (same IDs are replaced). Returns customers read.
  Future<int> importJson(String text) async {
    final j = jsonDecode(text) as Map<String, dynamic>;
    if (j['format'] != 'shams-installer-backup') throw const FormatException('not a Shams backup');
    final incoming = [for (final e in j['customers'] as List) Customer.fromJson(Map<String, dynamic>.from(e as Map))];
    final byId = {for (final c in customers) c.id: c};
    for (final c in incoming) {
      byId[c.id] = c;
    }
    customers = byId.values.toList();
    await _save();
    return incoming.length;
  }
}
