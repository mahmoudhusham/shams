import 'dart:convert';

import 'package:cryptography/cryptography.dart';

/// Public half of the activation key, embedded at build time:
/// `--dart-define=SHAMS_INSTALLER_PUBKEY=<base64url>` (GitHub variable,
/// printed by `scripts/issue_code.py gen-key`). Only in the `direct` build.
const kInstallerPublicKey = String.fromEnvironment('SHAMS_INSTALLER_PUBKEY');

class Activation {
  final String code;
  final String installerId;
  final String name;
  final DateTime expires; // valid through this day
  const Activation(this.code, this.installerId, this.name, this.expires);

  bool expiredAt(DateTime now) =>
      !now.isBefore(DateTime(expires.year, expires.month, expires.day + 1));
}

class ActivationError implements Exception {
  final String reason; // format | signature | noKey
  const ActivationError(this.reason);
  @override
  String toString() => 'ActivationError($reason)';
}

List<int> _unb64(String s) => base64Url.decode(s.padRight((s.length + 3) ~/ 4 * 4, '='));

/// Checks an `SHI1.<payload>.<signature>` code offline against the embedded
/// Ed25519 public key. A tampered code (any changed character) is rejected.
/// Expiry is not an error here: expired codes still open old records.
Future<Activation> verifyActivationCode(String code, {String publicKey = kInstallerPublicKey}) async {
  if (publicKey.isEmpty) throw const ActivationError('noKey');
  final parts = code.trim().split('.');
  if (parts.length != 3 || parts[0] != 'SHI1') throw const ActivationError('format');
  List<int> payload, sig, pub;
  try {
    payload = _unb64(parts[1]);
    sig = _unb64(parts[2]);
    pub = _unb64(publicKey);
  } catch (_) {
    throw const ActivationError('format');
  }
  final ok = await Ed25519().verify(payload,
      signature: Signature(sig, publicKey: SimplePublicKey(pub, type: KeyPairType.ed25519)));
  if (!ok) throw const ActivationError('signature');
  try {
    final j = jsonDecode(utf8.decode(payload)) as Map<String, dynamic>;
    return Activation(code.trim(), j['id'] as String, j['name'] as String, DateTime.parse(j['exp'] as String));
  } catch (_) {
    throw const ActivationError('format');
  }
}
