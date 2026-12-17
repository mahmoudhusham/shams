import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

/// Every file reachable through imports from [entry] inside this package.
Set<String> importGraph(String entry) {
  final seen = <String>{};
  final todo = [File(entry).absolute.path];
  final imp = RegExp(r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''', multiLine: true);
  final lib = Directory('lib').absolute.path;
  while (todo.isNotEmpty) {
    final f = File(todo.removeLast());
    if (!seen.add(f.path) || !f.existsSync()) continue;
    for (final m in imp.allMatches(f.readAsStringSync())) {
      final u = m[1]!;
      if (u.startsWith('dart:')) continue;
      if (u.startsWith('package:')) {
        seen.add(u);
        if (u.startsWith('package:shams/')) todo.add('$lib/${u.substring('package:shams/'.length)}');
        continue;
      }
      todo.add(File('${f.parent.path}/$u').absolute.path);
    }
  }
  return {for (final p in seen) p.replaceAll(r'\', '/')};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final entry in ['lib/main_play.dart', 'lib/main.dart']) {
    test('$entry does not compile in installer mode or the activation verifier', () {
      final g = importGraph(entry);
      expect(g.where((p) => p.contains('/installer/')), isEmpty);
      expect(g.where((p) => p.startsWith('package:cryptography')), isEmpty);
      expect(g.any((p) => p.endsWith('/bootstrap.dart')), isTrue); // the walk works
    });
  }

  test('lib/main_direct.dart does include installer mode', () {
    final g = importGraph('lib/main_direct.dart');
    expect(g.where((p) => p.contains('/installer/')), isNotEmpty);
  });

  test('only main_direct.dart imports lib/installer/', () {
    final offenders = [
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
        if (!f.path.contains('installer') &&
            !f.path.endsWith('main_direct.dart') &&
            RegExp(r'''import\s+['"][^'"]*installer/''').hasMatch(f.readAsStringSync()))
          f.path
    ];
    expect(offenders, isEmpty);
  });

  testWidgets('play build: no installer entry in any menu, no activation screen', (tester) async {
    final state = await pumpApp(tester, store: storeWith(workedProfile()));
    expect(state.installer, isNull);
    final list = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first;
    for (var i = 0; i < 40; i++) {
      await tester.drag(list, const Offset(0, -400));
      await tester.pumpAndSettle();
    }
    expect(find.textContaining('Installer'), findsNothing);
    expect(find.textContaining('activation', findRichText: true), findsNothing);
    // Settings menu too.
    await tester.tap(find.byTooltip('Settings').first);
    await tester.pumpAndSettle();
    final sl = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).last;
    for (var i = 0; i < 30; i++) {
      expect(find.textContaining('Installer'), findsNothing);
      await tester.drag(sl, const Offset(0, -400));
      await tester.pumpAndSettle();
    }
    await disposeApp(tester, state);
  });
}
