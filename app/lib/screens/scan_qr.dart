import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:shams_engine/shams_engine.dart';

import '../l10n/s.dart';
import '../state/scope.dart';
import 'quick_start.dart';

/// Camera scanner (on-device, offline). Pops with the scanned text.
class ScanQrScreen extends StatefulWidget {
  const ScanQrScreen({super.key});
  @override
  State<ScanQrScreen> createState() => _ScanQrScreenState();
}

class _ScanQrScreenState extends State<ScanQrScreen> {
  bool done = false;
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(s.t('qr.scanTitle'))),
      body: Stack(children: [
        MobileScanner(
          onDetect: (cap) {
            final v = cap.barcodes.map((b) => b.rawValue).whereType<String>().firstOrNull;
            if (v == null || done) return;
            done = true;
            Navigator.pop(context, v);
          },
          errorBuilder: (ctx, e) => Center(
              child: Padding(padding: const EdgeInsets.all(24), child: Text(s.t('qr.cameraError')))),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: Container(
            width: double.infinity,
            color: Colors.black54,
            padding: const EdgeInsets.all(16),
            child: Text(s.t('qr.scanHint'), style: const TextStyle(color: Colors.white), textAlign: TextAlign.center),
          ),
        ),
      ]),
    );
  }
}

/// Decodes an installer's QR code and opens a pre-filled Quick Start.
/// Returns false (and explains) when the code is not a Shams system code.
Future<bool> openImportedSystem(BuildContext context, String code, {String? profileName}) async {
  final app = context.appRead;
  final s = S.of(context);
  final SystemProfile p;
  try {
    p = decodeSystemQr(code,
        id: app.newProfileId(), name: profileName ?? s.t('profile.home'), importedAt: app.now());
  } on SystemQrException {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.t('qr.notShams'))));
    return false;
  }
  await Navigator.push(context,
      MaterialPageRoute(builder: (_) => QuickStartScreen(initial: p, profileName: profileName)));
  return true;
}

/// "Set up from my installer's QR code" (Quick Start, both builds).
class ImportQrButton extends StatelessWidget {
  final String? profileName;
  const ImportQrButton({super.key, this.profileName});
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return OutlinedButton.icon(
      icon: const Icon(Icons.qr_code_scanner_rounded),
      label: Text(s.t('qr.import')),
      onPressed: () async {
        final code = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const ScanQrScreen()));
        if (code == null || !context.mounted) return;
        await openImportedSystem(context, code, profileName: profileName);
      },
    );
  }
}

