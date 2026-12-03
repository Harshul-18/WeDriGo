import 'package:flutter_test/flutter_test.dart';

import 'package:wedrigo/core/calendar_export.dart';
import 'package:wedrigo/core/engine.dart';
import 'package:wedrigo/core/explain.dart';
import 'package:wedrigo/core/region.dart';
import 'package:wedrigo/core/rules.dart';

void main() {
  const gust = LimitRule(variable: 'wg_100m', op: Comparison.le, threshold: 12, unit: 'm/s');
  const cold = LimitRule(variable: 't_2m', op: Comparison.gt, threshold: -5, unit: '°C');
  const lightning = LimitRule(variable: 'lpi', op: Comparison.lt, threshold: 5, unit: '%');
  final end = DateTime.utc(2026, 2, 5, 14);

  test('the weather after the work, in plain words and without numbers', () {
    final soon = StepCheck(end.add(const Duration(hours: 1)), const [LimitBreach(gust, 15)]);
    final text = afterWorkText(soon, end);
    expect(text, 'The wind gusts get stronger soon after the work ends. Finish on time.');
    expect(text, isNot(contains(RegExp(r'\d'))));

    final right = StepCheck(end.add(const Duration(minutes: 10)), const [
      LimitBreach(cold, -8),
      LimitBreach(lightning, 20),
    ]);
    expect(
      afterWorkText(right, end),
      'It gets too cold and thunderstorms become likely right after the work ends. Finish on time.',
    );
  });

  test('weather around the site, in plain words without values or distances', () {
    final at = DateTime.utc(2026, 2, 5, 14, 20);
    final upstream = RegionWarning(
      area: RegionArea.upstream,
      step: StepCheck(at, const [LimitBreach(gust, 13), LimitBreach(lightning, 30)]),
      point: const GeoPoint(52.3, 8.0),
      distanceKm: 31,
      bearing: 270,
    );
    final text = plainRegionWarning(upstream);
    expect(text, startsWith('Strong wind gusts and thunderstorms west of the site may reach it around '));
    expect(text, isNot(contains('km')));
    expect(text, isNot(contains('m/s')));
    expect(text, isNot(contains('limit')));
  });

  test('a whole schedule as one calendar file', () {
    final start = DateTime.utc(2026, 2, 5, 8);
    final ics = buildIcsCalendar([
      for (var i = 0; i < 3; i++)
        (
          uid: 'job$i@wedrigo',
          start: start.add(Duration(days: i)),
          end: start.add(Duration(days: i, hours: 3)),
          summary: 'Job $i',
          location: 'Site',
          description: null,
          geo: null,
        ),
    ], now: start);
    expect('BEGIN:VEVENT'.allMatches(ics).length, 3);
    expect('BEGIN:VCALENDAR'.allMatches(ics).length, 1);
    expect(ics, contains('UID:job2@wedrigo'));
  });
}
