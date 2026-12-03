// A calendar file (.ics, RFC 5545) for a planned task, so a technician can
// put it in Google Calendar, Outlook or Apple Calendar.
//
// Times are written in UTC (…Z), so every calendar shows them in its own time
// zone. A reminder 30 minutes before asks to check WeDriGo again, because the
// forecast can change.

/// "20260205T080000Z".
String icsTime(DateTime t) {
  final u = t.toUtc();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${u.year.toString().padLeft(4, '0')}${two(u.month)}${two(u.day)}'
      'T${two(u.hour)}${two(u.minute)}${two(u.second)}Z';
}

/// Escapes text for an iCalendar value: backslash, comma, semicolon, newline.
String icsEscape(String s) => s
    .replaceAll(r'\', r'\\')
    .replaceAll(',', r'\,')
    .replaceAll(';', r'\;')
    .replaceAll('\r\n', r'\n')
    .replaceAll('\n', r'\n');

/// Folds a content line at 75 characters, continuing with a space (RFC 5545
/// 3.1). Counts characters, which is safe for the ASCII-heavy text used here.
String _fold(String line) {
  if (line.length <= 75) return line;
  final parts = <String>[line.substring(0, 75)];
  for (var i = 75; i < line.length; i += 74) {
    parts.add(
      ' ${line.substring(i, i + 74 > line.length ? line.length : i + 74)}',
    );
  }
  return parts.join('\r\n');
}

/// One calendar event.
typedef IcsEvent = ({
  String uid,
  DateTime start,
  DateTime end,
  String summary,
  String? location,
  String? description,
  ({double lat, double lon})? geo,
});

/// One event as a complete .ics file (CRLF line endings).
String buildIcs({
  required String uid,
  required DateTime start,
  required DateTime end,
  required String summary,
  required DateTime now,
  String? location,
  String? description,

  /// Site coordinates, so calendar apps can show the place on a map.
  ({double lat, double lon})? geo,
}) => buildIcsCalendar([
  (
    uid: uid,
    start: start,
    end: end,
    summary: summary,
    location: location,
    description: description,
    geo: geo,
  ),
], now: now);

/// Several events in one .ics file, e.g. a technician's whole schedule.
String buildIcsCalendar(List<IcsEvent> events, {required DateTime now}) {
  final lines = [
    'BEGIN:VCALENDAR',
    'VERSION:2.0',
    'PRODID:-//WeDriGo//Technician plan//EN',
    'CALSCALE:GREGORIAN',
    'METHOD:PUBLISH',
    for (final e in events) ...[
      'BEGIN:VEVENT',
      'UID:${e.uid}',
      'DTSTAMP:${icsTime(now)}',
      'DTSTART:${icsTime(e.start)}',
      'DTEND:${icsTime(e.end)}',
      'SUMMARY:${icsEscape(e.summary)}',
      if (e.location case final l? when l.isNotEmpty)
        'LOCATION:${icsEscape(l)}',
      if (e.geo case final g?)
        'GEO:${g.lat.toStringAsFixed(5)};${g.lon.toStringAsFixed(5)}',
      if (e.description case final d? when d.isNotEmpty)
        'DESCRIPTION:${icsEscape(d)}',
      'BEGIN:VALARM',
      'ACTION:DISPLAY',
      'TRIGGER:-PT30M',
      'DESCRIPTION:${icsEscape('Check WeDriGo again: the forecast may have changed.')}',
      'END:VALARM',
      'END:VEVENT',
    ],
    'END:VCALENDAR',
  ];
  return '${lines.map(_fold).join('\r\n')}\r\n';
}
