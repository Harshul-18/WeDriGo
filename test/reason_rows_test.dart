import 'package:flutter_test/flutter_test.dart';

import 'package:wedrigo/core/engine.dart';
import 'package:wedrigo/core/reason_rows.dart';
import 'package:wedrigo/core/rules.dart';
import 'package:wedrigo/core/weather.dart';

const site = Site(id: 'test', label: 'Test', lat: 0, lon: 0);
const task = TaskRule(
  id: 'repair',
  label: 'Repair',
  role: Role.technician,
  window: Duration(hours: 1),
  limits: [LimitRule(variable: 'wg_10m', op: Comparison.lt, threshold: 12, unit: 'm/s')],
);
final day = DateTime.utc(2026, 2, 5);

/// Gust values every 10 minutes from 08:00 UTC.
Assessment assess(List<double> gusts) {
  final rows = [
    for (var i = 0; i < gusts.length; i++)
      WeatherRow(time: day.add(Duration(hours: 8, minutes: 10 * i)), values: {'wg_10m': gusts[i]}),
  ];
  return assessTask(
    rows: rows,
    task: task,
    site: site,
    plannedStart: day.add(const Duration(hours: 8)),
    required: task.window!,
    periodEnd: rows.last.time.add(forecastStep),
  );
}

void main() {
  test('Go: the action line names the work slot, one ok row', () {
    final a = assess(List.filled(12, 5));
    expect(a.decision, Decision.go);
    expect(actionLine(a), startsWith('Work '));
    final rows = reasonRows(a);
    expect(rows.first.kind, ReasonKind.ok);
    expect(rows.first.title, 'All 1 weather limits hold');
    expect(reasonTitle(a), 'Why you can work');
  });

  test('Delay: action says the new start, rows name the hazard and window', () {
    final a = assess([15, 15, ...List.filled(10, 5)]);
    expect(a.decision, Decision.delay);
    expect(actionLine(a), allOf(startsWith('Start at '), contains(' instead (until ')));
    final rows = reasonRows(a);
    final hazard = rows.firstWhere((r) => r.kind == ReasonKind.hazard);
    expect(hazard.title, contains('15 m/s'));
    expect(hazard.detail, contains('Limit below 12 m/s'));
    // The value that breaks the limit is marked for colouring.
    expect(hazard.emphasis, '15 m/s');
    expect(hazard.title, contains(hazard.emphasis!));
    expect(rows.any((r) => r.kind == ReasonKind.window && r.title == 'Next safe window'), isTrue);
    expect(reasonTitle(a), startsWith('Why not at '));
  });

  test('No-Go: no window, worst value and how long the limit breaks', () {
    final a = assess([15, 18, 16, 14, 15, 17]);
    expect(a.decision, Decision.noGo);
    expect(actionLine(a), startsWith('No safe 1\u00A0h window before '));
    final rows = reasonRows(a);
    expect(rows.first.title, 'No safe 1 h window');
    final hazard = rows.firstWhere((r) => r.kind == ReasonKind.hazard);
    expect(hazard.title, contains('up to 18 m/s'));
    expect(hazard.detail, contains('broken for 1 h'));
  });

  test('a close margin becomes a Watch row; no night times are shown', () {
    final a = assess([5, 11.5, 5, 5, 5, 5]);
    expect(a.caution, isTrue);
    final rows = reasonRows(a);
    expect(rows.any((r) => r.kind == ReasonKind.watch && r.title.contains('11.5')), isTrue);
    expect(rows.firstWhere((r) => r.kind == ReasonKind.watch).emphasis, '11.5 m/s');
    expect(reasonTitle(a), 'What to watch');
    for (final r in rows) {
      expect(r.toString(), isNot(contains('must be down')));
      expect(r.toString(), isNot(contains('Latest safe start')));
    }
  });

  test('limit summary: worst value, when and how long a limit breaks, broken first', () {
    // Gusts 5, then 14 for 30 minutes from 08:20, then 11.5 (close to 12).
    final gusts = <double>[5, 5, 14, 14, 14, 11.5, 11.5, 5, 5, 5, 5, 5];
    final rows = [
      for (var i = 0; i < gusts.length; i++)
        WeatherRow(time: day.add(Duration(hours: 8, minutes: 10 * i)), values: {'wg_10m': gusts[i]}),
    ];
    final a = assess(gusts);
    final s = limitSummaries(a, rows).single;
    expect(s.worst, 14);
    expect(s.breaks, isTrue);
    expect(s.broken, const Duration(minutes: 30));
    expect(s.firstBreak, day.add(const Duration(hours: 8, minutes: 20)));
    expect(s.lastBreak, day.add(const Duration(hours: 8, minutes: 40)));
    expect(s.breakWord, 'too high');

    // Calm except 11.5: holds, but close to the limit.
    final calm = <double>[5, 5, 11.5, 5, 5, 5, 5, 5, 5, 5, 5, 5];
    final calmRows = [
      for (var i = 0; i < calm.length; i++)
        WeatherRow(time: day.add(Duration(hours: 8, minutes: 10 * i)), values: {'wg_10m': calm[i]}),
    ];
    final t = limitSummaries(assess(calm), calmRows).single;
    expect(t.breaks, isFalse);
    expect(t.tight, isTrue);
  });
}
