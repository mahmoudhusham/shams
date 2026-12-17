import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_compass/flutter_compass.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'services.dart';
import 'sqlite_store.dart';

/// Where the forecast workflow publishes (GitHub Pages):
/// `--dart-define=SHAMS_FORECAST_BASE=https://<user>.github.io/<repo>`.
const _forecastDefine = String.fromEnvironment('SHAMS_FORECAST_BASE');
const kForecastBase =
    _forecastDefine == '' ? 'https://mahmoudhusham.github.io/shams' : _forecastDefine;

/// Opens the on-device SQLite database and, once, moves data saved by
/// earlier builds (SharedPreferences) into it.
Future<SqliteStore> openStore() async {
  final dir = await getDatabasesPath();
  final store = await SqliteStore.open(databaseFactory, p.join(dir, 'shams.db'));
  try {
    final prefs = await SharedPreferences.getInstance();
    final old = <String, String>{
      for (final k in prefs.getKeys())
        if (prefs.get(k) is String) k: prefs.getString(k)!
    };
    if (old.isNotEmpty) await store.migrateFrom(old, removeOld: prefs.remove);
  } catch (_) {/* nothing to migrate */}
  return store;
}

/// Shams API (Render): `--dart-define=SHAMS_API=https://<service>.onrender.com`.
const _apiDefine = String.fromEnvironment('SHAMS_API');
const kApiBase = _apiDefine == '' ? 'https://shams-api-2e8i.onrender.com' : _apiDefine;

class HttpContributionApi implements ContributionApi {
  final String base;
  final http.Client client;
  HttpContributionApi({this.base = kApiBase, http.Client? client}) : client = client ?? http.Client();

  @override
  Future<void> post(Map<String, Object?> payload) async {
    final r = await client.post(Uri.parse('$base/contribute'),
        headers: {'content-type': 'application/json'}, body: jsonEncode(payload));
    if (r.statusCode != 201) throw HttpException('HTTP ${r.statusCode}');
  }
}

class PagesForecastApi implements ForecastApi {
  final String base;
  final http.Client client;
  PagesForecastApi({this.base = kForecastBase, http.Client? client})
      : client = client ?? http.Client();

  @override
  Future<Map<String, dynamic>> areaFile(String areaId) async {
    final uri = Uri.parse('$base/forecast/${Uri.encodeComponent(areaId)}.json');
    final r = await client.get(uri).timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) throw HttpException('HTTP ${r.statusCode}');
    return jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
  }
}

class TtsSpeaker implements Speaker {
  final FlutterTts tts = FlutterTts();
  @override
  Future<void> speak(String text, {required String lang}) async {
    await tts.setLanguage(lang == 'ar' ? 'ar' : 'en-US');
    await tts.setSpeechRate(0.45);
    await tts.speak(text);
  }

  @override
  Future<void> stop() => tts.stop();
}

class PlatformSharer implements Sharer {
  @override
  Future<void> shareImage(Uint8List png, String text) async {
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/shams_${DateTime.now().millisecondsSinceEpoch}.png');
    await f.writeAsBytes(png);
    await Share.shareXFiles([XFile(f.path, mimeType: 'image/png')], text: text);
  }

  @override
  Future<void> shareText(String text) => Share.share(text);

  @override
  Future<void> shareFile(Uint8List bytes, String fileName, String mime, String text) async {
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/$fileName');
    await f.writeAsBytes(bytes);
    await Share.shareXFiles([XFile(f.path, mimeType: mime)], text: text);
  }
}

/// Google ML Kit text recognition — on-device, works offline.
class MlKitScanner implements LabelScanner {
  @override
  Future<String?> scan() async {
    final img = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 85);
    if (img == null) return null;
    final rec = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final r = await rec.processImage(InputImage.fromFilePath(img.path));
      return r.text;
    } finally {
      await rec.close();
    }
  }
}

class PlatformCompass implements CompassReader {
  @override
  Future<double?> heading() async {
    final events = FlutterCompass.events;
    if (events == null) return null;
    try {
      // Average a few readings for stability.
      final xs = <double>[];
      await for (final e in events.timeout(const Duration(seconds: 3))) {
        if (e.heading != null) xs.add(e.heading!);
        if (xs.length >= 5) break;
      }
      if (xs.isEmpty) return null;
      return xs.reduce((a, b) => a + b) / xs.length;
    } on TimeoutException {
      return null;
    }
  }
}

class LocalNotifier implements Notifier {
  final _plugin = FlutterLocalNotificationsPlugin();

  @override
  Future<void> init() async {
    tzdata.initializeTimeZones();
    tz.setLocalLocation(tz.getLocation('Africa/Khartoum'));
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    await _plugin.initialize(const InitializationSettings(android: android));
    await _plugin
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.requestNotificationsPermission();
  }

  NotificationDetails _details({bool alarm = false, bool silent = false}) => NotificationDetails(
        android: AndroidNotificationDetails(
          alarm ? 'shams_alarm' : (silent ? 'shams_silent' : 'shams_main'),
          alarm ? 'Battery test' : (silent ? 'Quiet reminders' : 'Shams'),
          importance: alarm ? Importance.max : (silent ? Importance.low : Importance.defaultImportance),
          priority: alarm ? Priority.max : Priority.defaultPriority,
          playSound: !silent,
          enableVibration: !silent,
          category: alarm ? AndroidNotificationCategory.alarm : null,
        ),
      );

  @override
  Future<void> show(int id, String title, String body, {bool silent = false}) =>
      _plugin.show(id, title, body, _details(silent: silent));

  @override
  Future<void> schedule(int id, DateTime at, String title, String body,
      {bool alarm = false, bool silent = false}) {
    return _plugin.zonedSchedule(
      id,
      title,
      body,
      tz.TZDateTime.from(at, tz.local),
      _details(alarm: alarm, silent: silent),
      androidScheduleMode:
          alarm ? AndroidScheduleMode.alarmClock : AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
    );
  }

  @override
  Future<void> cancel(int id) => _plugin.cancel(id);
}

Future<Services> platformServices() async {
  return Services(
    store: await openStore(),
    contrib: HttpContributionApi(),
    api: PagesForecastApi(),
    speaker: TtsSpeaker(),
    sharer: PlatformSharer(),
    scanner: MlKitScanner(),
    compass: PlatformCompass(),
    notifier: LocalNotifier(),
  );
}
