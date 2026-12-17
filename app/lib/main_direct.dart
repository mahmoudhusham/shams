// `direct` build: family app + installer mode (APK on GitHub Releases).
//   flutter build apk --flavor direct -t lib/main_direct.dart
//     --dart-define=SHAMS_INSTALLER_PUBKEY=<public key>
import 'bootstrap.dart';
import 'installer/installer_module.dart';

Future<void> main() => runShams(installer: DirectInstaller());
