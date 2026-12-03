import 'package:flutter_test/flutter_test.dart';

import 'package:wedrigo/core/calendar_export.dart';

void main() {
  final start = DateTime.utc(2026, 2, 5, 10, 40);
  final ics = buildIcs(
    uid: 'repair-20260205T104000Z-fake@wedrigo',
    start: start,
    end: start.add(const Duration(hours: 3)),
    now: DateTime.utc(2026, 2, 2, 6, 10),
    summary: 'Blade delamination repair',
    location: 'FAKE test site (synthetic data)',
    geo: (lat: 52.27, lon: 8.444),
    description: 'Work slot: Thu 5 Feb 10:40–13:40\nWind gusts 16.3 m/s; limit 12, at 08:00',
  );

  test('one event with the work slot in UTC', () {
    expect(ics, startsWith('BEGIN:VCALENDAR\r\n'));
    expect(ics, endsWith('END:VCALENDAR\r\n'));
    expect(ics, contains('DTSTART:20260205T104000Z\r\n'));
    expect(ics, contains('DTEND:20260205T134000Z\r\n'));
    expect(ics, contains('SUMMARY:Blade delamination repair\r\n'));
  });

  test('site as location and coordinates', () {
    expect(ics, contains('LOCATION:FAKE test site (synthetic data)\r\n'));
    expect(ics, contains('GEO:52.27000;8.44400\r\n'));
  });

  test('reminder 30 minutes before to check again', () {
    expect(ics, contains('BEGIN:VALARM\r\nACTION:DISPLAY\r\nTRIGGER:-PT30M\r\n'));
  });

  test('text is escaped and long lines are folded', () {
    expect(icsEscape('a, b; c\nd'), r'a\, b\; c\nd');
    for (final line in ics.split('\r\n')) {
      expect(line.length, lessThanOrEqualTo(75));
    }
    // Unfolding (remove CRLF + space) gives back the escaped description.
    final unfolded = ics.replaceAll('\r\n ', '');
    expect(unfolded, contains(r'DESCRIPTION:Work slot: Thu 5 Feb 10:40–13:40\nWind gusts 16.3 m/s\; limit 12\, at 08:00'));
  });
}
