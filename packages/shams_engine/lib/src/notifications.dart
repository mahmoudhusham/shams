/// Notification policy: at most one per day (storm alert beats others),
/// quiet hours 22:00–07:00 except the battery-test end prompt the user asked
/// for.
enum NoteKind { stormAlert, windAlert, cleanPanels, batteryRetest, dailyLog, batteryTestEnd, batteryTestReading, installerReminder }

class NoteCandidate {
  final NoteKind kind;
  final DateTime at;
  const NoteCandidate(this.kind, this.at);
}

int priority(NoteKind k) => switch (k) {
      NoteKind.batteryTestEnd => 100, // user asked for it
      NoteKind.stormAlert => 90,
      NoteKind.windAlert => 80,
      NoteKind.cleanPanels => 50,
      NoteKind.batteryRetest => 40,
      NoteKind.installerReminder => 30,
      NoteKind.dailyLog => 20,
      NoteKind.batteryTestReading => 10,
    };

bool isQuietHour(DateTime t) => t.hour >= 22 || t.hour < 7;

/// Silent notifications (test readings) don't count toward the daily cap.
bool isSilent(NoteKind k) => k == NoteKind.batteryTestReading;

/// Pick which candidates may be shown. [alreadySentOn] = dates (y-m-d) on
/// which a counted notification was already shown.
List<NoteCandidate> selectNotifications(List<NoteCandidate> candidates,
    {Set<DateTime> alreadySentOn = const {}}) {
  final out = <NoteCandidate>[];
  final byDay = <DateTime, List<NoteCandidate>>{};
  for (final c in candidates) {
    if (c.kind == NoteKind.batteryTestEnd) {
      out.add(c); // always, even in quiet hours
      continue;
    }
    if (isSilent(c.kind)) {
      if (!isQuietHour(c.at)) out.add(c);
      continue;
    }
    if (isQuietHour(c.at)) continue;
    final d = DateTime(c.at.year, c.at.month, c.at.day);
    byDay.putIfAbsent(d, () => []).add(c);
  }
  for (final e in byDay.entries) {
    if (alreadySentOn.contains(e.key)) continue;
    e.value.sort((a, b) => priority(b.kind).compareTo(priority(a.kind)));
    out.add(e.value.first);
  }
  out.sort((a, b) => a.at.compareTo(b.at));
  return out;
}
