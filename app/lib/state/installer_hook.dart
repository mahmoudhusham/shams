import 'package:flutter/widgets.dart';

import 'app_state.dart';

/// Installer mode is compiled only into the `direct` build
/// (lib/main_direct.dart → lib/installer/). The family app (and the `play`
/// build) sees only this interface and gets `null`.
abstract class InstallerModule {
  /// Entry on Home's tools list (activate, or switch to installer mode).
  Widget entryTile(BuildContext context);

  /// The installer workspace, shown instead of Home while installer mode is on.
  Widget home(BuildContext context);

  /// Today's customer reminder (battery near 80 %, panels likely dusty), or
  /// null. Shares the one-notification-a-day limit.
  Future<({String title, String body})?> dailyReminder(AppState app);
}
