// The organisers' final rules: working hours 08:00–17:00 UTC, one working
// day per technician check, the 12 scenarios and the bundled forecast.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wedrigo/core/config.dart';
import 'package:wedrigo/core/engine.dart';
import 'package:wedrigo/core/format.dart';
import 'package:wedrigo/core/rules.dart';
import 'package:wedrigo/core/scenarios.dart';
import 'package:wedrigo/core/weather.dart';

const site = Site(id: 'test', label: 'Test', lat: 54.2, lon: 8.9);
final day = DateTime.utc(2025, 1, 2);

const repair = TaskRule(
  id: 'repair',
  label: 'Blade repair',
  role: Role.technician,
  window: Duration(hours: 3),
  limits: [LimitRule(variable: 'wg_100m', op: Comparison.le, threshold: 12, unit: 'm/s')],
);

const access = TaskRule(
  id: 'access',
  label: 'Site access',
  role: Role.manager,
  window: null,
  limits: [LimitRule(variable: 'wg_100m', op: Comparison.le, threshold: 20, unit: 'm/s')],
);

/// One row every 10 minutes for the whole day; [gust] gives the value at a time.
List<WeatherRow> dayRows(double Function(DateTime t) gust) => [
      for (var i = 0; i < 144; i++)
        WeatherRow(
          time: day.add(Duration(minutes: 10 * i)),
          values: {'wg_100m': gust(day.add(Duration(minutes: 10 * i)))},
        ),
    ];

Assessment check(List<WeatherRow> rows, TaskRule task, {int startMinutes = workStartMinutes}) {
  final end = siteTimeToUtc(day, workEndMinutes);
  final start = siteTimeToUtc(day, task.window == null ? workStartMinutes : startMinutes);
  return checkTask(
    rows: rows,
    task: task,
    site: site,
    plannedStart: start,
    required: task.window ?? end.difference(start),
    periodEnd: end,
  );
}

void main() {
  test('times are UTC, labelled UTC, with local time as a hint', () {
    final eight = siteTimeToUtc(day, 8 * 60);
    expect(eight, DateTime.utc(2025, 1, 2, 8));
    expect(formatClock(eight), '08:00 UTC');
    expect(formatSlot(eight, eight.add(const Duration(hours: 3))), '08:00 – 11:00 UTC');
    expect(formatLocal(eight), '09:00 local'); // winter: UTC+1
  });

  test('Go: the window fits from 08:00 UTC', () {
    expect(check(dayRows((_) => 5), repair).decision, Decision.go);
  });

  test('Delay: a later window the same working day', () {
    final a = check(dayRows((t) => t.hour < 10 ? 15 : 5), repair);
    expect(a.decision, Decision.delay);
    expect(a.workSlot!.start, DateTime.utc(2025, 1, 2, 10));
  });

  test('No-Go: a window that only fits after 17:00 does not count', () {
    // Calm only from 15:00: 3 h would end at 18:00, after working hours.
    final a = check(dayRows((t) => t.hour < 15 ? 15 : 5), repair);
    expect(a.decision, Decision.noGo);
  });

  test('a window may end exactly at 17:00', () {
    final a = check(dayRows((t) => t.hour < 14 ? 15 : 5), repair);
    expect(a.decision, Decision.delay);
    expect(a.workSlot!.end, DateTime.utc(2025, 1, 2, 17));
  });

  test('site access needs all of 08:00–17:00: Go or No-Go', () {
    expect(check(dayRows((t) => t.hour < 8 || t.hour >= 17 ? 30 : 10), access).decision, Decision.go);
    expect(check(dayRows((t) => t.hour == 16 ? 25 : 10), access).decision, Decision.noGo);
  });

  test('ia_bld1 "0, no icing" is <= 0', () {
    const ice = LimitRule(variable: 'ia_bld1', op: Comparison.le, threshold: 0);
    expect(ice.isSatisfied(0), isTrue);
    expect(ice.isSatisfied(0.01), isFalse);
  });

  group('organiser files', () {
    final rules = buildRuleSet(
      thresholdsCsv: File('assets/thresholds.csv').readAsStringSync(),
      sitesCsv: File('assets/sites.csv').readAsStringSync(),
    );
    final scenarios = parseScenariosCsv(File('assets/scenarios.csv').readAsStringSync());

    test('six tasks, four sites, the variables at 100 m', () {
      expect(rules.tasks, hasLength(6));
      expect(rules.sites.keys, ['suderdeich', 'schonwohld', 'natenstedt', 'leiferde']);
      expect(rules.variables, {'ws_100m', 'wg_100m', 'lpi', 'tp_1h', 'ia_bld1', 't_2m', 'r_100m'});
    });

    test('12 scenarios: tasks 1–3 manager over 5 days, 4–6 technician on 1 day', () {
      expect(scenarios, hasLength(12));
      for (final s in scenarios) {
        expect(rules.tasks[s.taskId], isNotNull, reason: s.id);
        expect(rules.sites[s.siteId], isNotNull, reason: s.id);
        expect(rules.tasks[s.taskId]!.role, s.role, reason: s.id);
        expect(s.days, s.role == Role.manager ? 5 : 1, reason: s.id);
      }
    });

    test('the bundled forecast covers every scenario day', () {
      final bundled = parseBundledForecast(File('assets/demo_forecast.json').readAsStringSync(), rules.variables);
      for (final s in scenarios) {
        final from = siteTimeToUtc(s.dateIni, workStartMinutes);
        final to = siteTimeToUtc(s.dateIni.add(Duration(days: s.days - 1)), workEndMinutes);
        expect(bundled.any((b) => b.covers(s.siteId, from, to, rules.variables)), isTrue, reason: s.id);
      }
    });
  });
}
