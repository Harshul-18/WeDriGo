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
}) {
  final lines = [
    'BEGIN:VCALENDAR',
    'VERSION:2.0',
    'PRODID:-//WeDriGo//Technician plan//EN',
    'CALSCALE:GREGORIAN',
    'METHOD:PUBLISH',
    'BEGIN:VEVENT',
    'UID:$uid',
    'DTSTAMP:${icsTime(now)}',
    'DTSTART:${icsTime(start)}',
    'DTEND:${icsTime(end)}',
    'SUMMARY:${icsEscape(summary)}',
    if (location != null && location.isNotEmpty)
      'LOCATION:${icsEscape(location)}',
    if (geo != null)
      'GEO:${geo.lat.toStringAsFixed(5)};${geo.lon.toStringAsFixed(5)}',
    if (description != null && description.isNotEmpty)
      'DESCRIPTION:${icsEscape(description)}',
    'BEGIN:VALARM',
    'ACTION:DISPLAY',
    'TRIGGER:-PT30M',
    'DESCRIPTION:${icsEscape('Check WeDriGo again: the forecast may have changed.')}',
    'END:VALARM',
    'END:VEVENT',
    'END:VCALENDAR',
  ];
  return '${lines.map(_fold).join('\r\n')}\r\n';
}
