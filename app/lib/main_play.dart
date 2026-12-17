// `play` build: family app only. Must never import lib/installer/ (a test
// walks the import graph to make sure the activation verifier is not
// compiled in).
import 'bootstrap.dart';

Future<void> main() => runShams();
