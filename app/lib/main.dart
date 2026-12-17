// `play` build (Google Play / family app only): no installer mode.
//   flutter run --flavor play -t lib/main_play.dart
// This file is the same as main_play.dart so plain `flutter test` and
// tooling that expects lib/main.dart get the family app.
import 'bootstrap.dart';

Future<void> main() => runShams();
