import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'services/platform.dart';
import 'state/app_data.dart';
import 'state/app_state.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final services = await platformServices();
  final data = await AppData.load(rootBundle);
  final state = AppState(services, data);
  await state.load();
  try {
    await services.notifier.init();
  } catch (_) {/* notifications are optional */}
  runApp(_Lifecycle(state: state, child: ShamsApp(state: state)));
  // Online is optional: refresh the cached forecast in the background.
  state.refreshForecast();
}

/// Refresh the forecast when the app comes back to the foreground.
class _Lifecycle extends StatefulWidget {
  final AppState state;
  final Widget child;
  const _Lifecycle({required this.state, required this.child});
  @override
  State<_Lifecycle> createState() => _LifecycleState();
}

class _LifecycleState extends State<_Lifecycle> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) {
      final f = widget.state.forecast;
      final stale = f == null || f.age(DateTime.now()) > const Duration(hours: 1);
      if (stale) widget.state.refreshForecast();
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
