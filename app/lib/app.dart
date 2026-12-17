import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'l10n/s.dart';
import 'screens/home.dart';
import 'screens/quick_start.dart';
import 'state/app_state.dart';
import 'state/scope.dart';
import 'ui/theme.dart';

class ShamsApp extends StatelessWidget {
  final AppState state;
  const ShamsApp({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: state,
      child: ListenableBuilder(
        listenable: state,
        builder: (context, _) {
          final s = S(state.settings.lang);
          state.translate = s.t;
          return MaterialApp(
            title: s.t('app.name'),
            debugShowCheckedModeBanner: false,
            locale: state.locale,
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            theme: buildTheme(Brightness.light),
            darkTheme: buildTheme(Brightness.dark),
            themeMode: state.themeMode,
            themeAnimationDuration: Motion.base,
            builder: (context, child) {
              final mq = MediaQuery.of(context);
              final scale = state.settings.largeText ? 1.3 : 1.0;
              return MediaQuery(
                data: mq.copyWith(
                    textScaler: TextScaler.linear(mq.textScaler.scale(1) * scale)),
                child: child!,
              );
            },
            home: const _Root(),
          );
        },
      ),
    );
  }
}

/// Switches between Quick Start (first launch) and Home.
class _Root extends StatelessWidget {
  const _Root();
  @override
  Widget build(BuildContext context) =>
      context.app.installerMode
          ? context.app.installer!.home(context)
          : context.app.onboarded
              ? const HomeScreen()
              : const QuickStartScreen();
}
