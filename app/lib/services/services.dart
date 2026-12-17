import 'dart:typed_data';


/// Key-value storage (SharedPreferences in the app, in-memory in tests).
abstract class KeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> remove(String key);
}

/// Static forecast files published every 3 h by the GitHub Actions workflow
/// (`forecast/{area}.json` on GitHub Pages, all facings in one file). Never
/// per-user Open-Meteo calls from the phone. Throws on network error.
abstract class ForecastApi {
  Future<Map<String, dynamic>> areaFile(String areaId);
}

/// The Shams API `/contribute` (opt-in anonymous test summaries). Throws on
/// any network or server error; the caller keeps the item queued.
abstract class ContributionApi {
  Future<void> post(Map<String, Object?> payload);
}

/// Default: no network (tests and offline). Every post fails → stays queued.
class NoContributionApi implements ContributionApi {
  const NoContributionApi();
  @override
  Future<void> post(Map<String, Object?> payload) => Future.error(const NetworkUnavailable());
}

abstract class Speaker {
  Future<void> speak(String text, {required String lang});
  Future<void> stop();
}

abstract class Sharer {
  /// Share a PNG image with a text (WhatsApp picks both up).
  Future<void> shareImage(Uint8List png, String text);
  Future<void> shareText(String text);

  /// Share a file (PDF report, installer backup).
  Future<void> shareFile(Uint8List bytes, String fileName, String mime, String text);
}

/// On-device OCR. Returns null when the user cancels.
abstract class LabelScanner {
  Future<String?> scan();
}

/// Phone compass heading in degrees (0 = north), or null if unavailable.
abstract class CompassReader {
  Future<double?> heading();
}

abstract class Notifier {
  Future<void> init();
  Future<void> show(int id, String title, String body, {bool silent = false});
  Future<void> schedule(int id, DateTime at, String title, String body,
      {bool alarm = false, bool silent = false});
  Future<void> cancel(int id);
}

abstract class Clock {
  DateTime now();
}

class SystemClock implements Clock {
  const SystemClock();
  @override
  DateTime now() => DateTime.now();
}

class Services {
  final KeyValueStore store;
  final ForecastApi api;
  final Speaker speaker;
  final Sharer sharer;
  final LabelScanner scanner;
  final CompassReader compass;
  final Notifier notifier;
  final Clock clock;
  final ContributionApi contrib;
  const Services({
    required this.store,
    required this.api,
    required this.speaker,
    required this.sharer,
    required this.scanner,
    required this.compass,
    required this.notifier,
    this.clock = const SystemClock(),
    this.contrib = const NoContributionApi(),
  });
}

/// In-memory implementations (tests, and safe fallbacks).
class MemoryStore implements KeyValueStore {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> remove(String key) async => data.remove(key);
}

class OfflineApi implements ForecastApi {
  const OfflineApi();
  @override
  Future<Map<String, dynamic>> areaFile(String areaId) =>
      Future.error(const NetworkUnavailable());
}

class NetworkUnavailable implements Exception {
  const NetworkUnavailable();
}

class SilentSpeaker implements Speaker {
  final List<String> spoken = [];
  @override
  Future<void> speak(String text, {required String lang}) async => spoken.add(text);
  @override
  Future<void> stop() async {}
}

class NoopSharer implements Sharer {
  final List<String> shared = [];
  @override
  Future<void> shareImage(Uint8List png, String text) async => shared.add(text);
  @override
  Future<void> shareText(String text) async => shared.add(text);
  final List<String> files = [];
  @override
  Future<void> shareFile(Uint8List bytes, String fileName, String mime, String text) async {
    files.add(fileName);
    shared.add(text);
  }
}

class NoScanner implements LabelScanner {
  final String? text;
  const NoScanner([this.text]);
  @override
  Future<String?> scan() async => text;
}

class NoCompass implements CompassReader {
  final double? value;
  const NoCompass([this.value]);
  @override
  Future<double?> heading() async => value;
}

class NoopNotifier implements Notifier {
  final List<String> log = [];
  @override
  Future<void> init() async {}
  @override
  Future<void> show(int id, String title, String body, {bool silent = false}) async =>
      log.add('show:$id:$title');
  @override
  Future<void> schedule(int id, DateTime at, String title, String body,
          {bool alarm = false, bool silent = false}) async =>
      log.add('schedule:$id:$at:$title');
  @override
  Future<void> cancel(int id) async => log.add('cancel:$id');
}
