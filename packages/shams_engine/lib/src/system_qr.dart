import 'dart:convert';
import 'dart:io' show ZLibCodec;

import 'models.dart';

/// QR setup for the family: the installer's phone encodes the system
/// profile (panels, strings, battery, inverter, devices, area); the family
/// scans it. The code carries no installer name or ID, no customer name and
/// no test results.
const kSystemQrPrefix = 'SHAMS1:';

/// Profile fields that travel in the QR (everything else stays behind).
const _qrFields = ['areaId', 'panels', 'battery', 'inverter', 'devices', 'grid', 'unknowns'];

String encodeSystemQr(SystemProfile p) {
  final j = p.toJson();
  final slim = {for (final k in _qrFields) k: j[k]};
  final bytes = ZLibCodec(level: 9).encode(utf8.encode(jsonEncode(slim)));
  return '$kSystemQrPrefix${base64Url.encode(bytes).replaceAll('=', '')}';
}

class SystemQrException implements Exception {
  final String message;
  const SystemQrException(this.message);
  @override
  String toString() => 'SystemQrException: $message';
}

/// Decodes a scanned code into a new profile for this phone. [importedAt]
/// starts the battery-test day counter.
SystemProfile decodeSystemQr(String code,
    {required String id, required String name, required DateTime importedAt}) {
  if (!code.startsWith(kSystemQrPrefix)) {
    throw const SystemQrException('not a Shams system code');
  }
  try {
    var b64 = code.substring(kSystemQrPrefix.length);
    b64 = b64.padRight((b64.length + 3) ~/ 4 * 4, '=');
    final j = jsonDecode(utf8.decode(ZLibCodec().decode(base64Url.decode(b64)))) as Map<String, dynamic>;
    return SystemProfile.fromJson({
      for (final k in _qrFields)
        if (j.containsKey(k)) k: j[k],
      'id': id,
      'name': name,
      'importedAt': importedAt.toIso8601String(),
    });
  } catch (e) {
    throw SystemQrException('damaged code: $e');
  }
}
