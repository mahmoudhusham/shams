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
import 'package:shams_engine/shams_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'services.dart';

/// Backend base URL: `--dart-define=SHAMS_API=https://api.example.org`.
/// Default targets a local backend from the Android emulator.
/// An empty define (CI with no `SHAMS_API` variable set) also uses the default.
const _apiDefine = String.fromEnvironment('SHAMS_API');
const kApiBase = _apiDefine == '' ? 'http://10.0.2.2:8000' : _apiDefine;

class PrefsStore implements KeyValueStore {
  final SharedPreferences prefs;
  PrefsStore(this.prefs);
  @override
  Future<String?> read(String key) async => prefs.getString(key);
  @override
  Future<void> write(String key, String value) => prefs.setString(key, value);
  @override
  Future<void> remove(String key) => prefs.remove(key);
}

class HttpForecastApi implements ForecastApi {
  final String base;
  final http.Client client;
  HttpForecastApi({this.base = kApiBase, http.Client? client})
      : client = client ?? http.Client();

  Future<Map<String, dynamic>> _get(String path, Map<String, String> q) async {
    final uri = Uri.parse('$base$path').replace(queryParameters: q);
    final r = await client.get(uri).timeout(const Duration(seconds: 12));
    if (r.statusCode != 200) throw HttpException('HTTP ${r.statusCode}');
    return jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
  }

  @override
  Future<Forecast> forecast(String areaId, Facing facing) async =>
      Forecast.fromJson(await _get('/forecast', {'area': areaId, 'facing': facing.forecastFacing.name}));

  @override
  Future<({double gti, double airC, DateTime at})> now(String areaId, Facing facing) async {
    final j = await _get('/now', {'area': areaId, 'facing': facing.forecastFacing.name});
    return (
      gti: (j['gti'] as num).toDouble(),
      airC: (j['temp'] as num).toDouble(),
      at: DateTime.parse(j['time'] as String),
    );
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
  final prefs = await SharedPreferences.getInstance();
  return Services(
    store: PrefsStore(prefs),
    api: HttpForecastApi(),
    speaker: TtsSpeaker(),
    sharer: PlatformSharer(),
    scanner: MlKitScanner(),
    compass: PlatformCompass(),
    notifier: LocalNotifier(),
  );
}
