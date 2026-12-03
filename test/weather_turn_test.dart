import 'package:flutter_test/flutter_test.dart';
import 'package:wedrigo/core/engine.dart';
import 'package:wedrigo/core/rules.dart';
import 'package:wedrigo/core/weather.dart';
import 'package:wedrigo/state/app_state.dart';

final _day = DateTime.utc(2025, 1, 1);
final _task = TaskRule(
  id: 'crane',
  label: 'Crane',
  role: Role.manager,
  window: const Duration(hours: 4),
  limits: [LimitRule(variable: 'wg_100m', op: Comparison.le, threshold: 12, unit: 'm/s')],
);

DateTime _at(int h, [int m = 0]) => _day.add(Duration(hours: h, minutes: m));

List<WeatherRow> _rows(Set<DateTime> gusty) => [
      for (var i = 0; i <= 24 * 6; i++)
        WeatherRow(
          time: _day.add(Duration(minutes: 10 * i)),
          values: {'wg_100m': gusty.contains(_day.add(Duration(minutes: 10 * i))) ? 16.4 : 5},
        ),
    ];

void main() {
  final slot = TimeSlot(_at(9), _at(13));

  test('finds a break 30 min after the slot (the Go stays a Go)', () {
    final t = weatherTurnAfter(rows: _rows({_at(13, 30)}), task: _task, slot: slot);
    expect(t?.time, _at(13, 30));
    expect(t!.breaches.single.value, 16.4);
  });

  test('the step at the slot end counts, 4 h after is the last one', () {
    expect(weatherTurnAfter(rows: _rows({_at(13)}), task: _task, slot: slot)?.time, _at(13));
    expect(weatherTurnAfter(rows: _rows({_at(17)}), task: _task, slot: slot)?.time, _at(17));
    expect(weatherTurnAfter(rows: _rows({_at(17, 10)}), task: _task, slot: slot), isNull);
  });

  test('breaks before or inside the slot are not a turn after it', () {
    expect(weatherTurnAfter(rows: _rows({_at(8), _at(10)}), task: _task, slot: slot), isNull);
  });

  group('WeekResult.bestDay', () {
    const site = Site(id: 's', label: 'S', lat: 0, lon: 0);
    final snap = ForecastSnapshot(siteId: 's', from: _day, to: _day, fetchedAt: _day, rows: const []);
    Assessment go(int h) => checkTask(
          rows: _rows({}),
          task: _task,
          site: site,
          plannedStart: _at(h),
          required: const Duration(hours: 4),
          periodEnd: _at(h + 6),
        );
    final turn = StepCheck(_at(13, 30), const []);

    test('a clean Go beats an earlier Go with weather turning after it', () {
      final days = [
        DayResult(_day, go(9), turn: turn),
        DayResult(_day.add(const Duration(days: 1)), go(9)),
      ];
      final week = WeekResult(site, _task, days, snap);
      expect(identical(week.bestDay, days[1]), isTrue);
      expect(week.bestWhy, 'Earliest day with no warnings');
    });

    test('with a warning on every Go, the earliest Go is best', () {
      final days = [DayResult(_day, go(9), turn: turn), DayResult(_day, null)];
      final week = WeekResult(site, _task, days, snap);
      expect(identical(week.bestDay, days[0]), isTrue);
      expect(week.bestWhy, 'Earliest Go day; every day has a warning');
    });
  });
}
