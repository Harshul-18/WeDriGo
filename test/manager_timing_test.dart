import 'package:flutter_test/flutter_test.dart';
import 'package:wedrigo/core/engine.dart';
import 'package:wedrigo/core/explain.dart';
import 'package:wedrigo/core/rules.dart';
import 'package:wedrigo/core/weather.dart';

final _day = DateTime.utc(2025, 1, 1);
const _site = Site(id: 'test', label: 'Test', lat: 52.27, lon: 8.444);
final _task = TaskRule(
  id: 'manager-task',
  label: 'Manager task',
  role: Role.manager,
  window: const Duration(hours: 2),
  limits: [LimitRule(variable: 'wg_10m', op: Comparison.lt, threshold: 12, unit: 'm/s')],
);

DateTime _at(int hours, [int minutes = 0]) => _day.add(Duration(hours: hours, minutes: minutes));

/// 10-minute rows for the whole day with calm wind, except gusts of 15 m/s
/// at [breaches] and no wind value at [noValue].
List<WeatherRow> _rows({List<DateTime> breaches = const [], List<DateTime> noValue = const []}) => [
      for (var i = 0; i <= 24 * 6; i++)
        WeatherRow(
          time: _day.add(Duration(minutes: 10 * i)),
          values: noValue.contains(_day.add(Duration(minutes: 10 * i)))
              ? const {}
              : {'wg_10m': breaches.contains(_day.add(Duration(minutes: 10 * i))) ? 15 : 5},
        ),
    ];

Assessment _assess(
  List<WeatherRow> rows, {
  DateTime? cutoff,
  bool Function(TimeSlot slot)? nearbyWeatherAllows,
}) =>
    assessManagerDay(
      rows: rows,
      task: _task,
      site: _site,
      workStart: _at(7),
      workEnd: _at(17),
      required: const Duration(hours: 2),
      cutoff: cutoff ?? _day,
      nearbyWeatherAllows: nearbyWeatherAllows,
    );

BufferCheck _buffer(List<WeatherRow> rows, TimeSlot slot, {DateTime? cutoff}) => checkSlotBuffer(
      rowsByTime: {for (final r in rows) r.time: r},
      task: _task,
      slot: slot,
      cutoff: cutoff ?? _day,
    );

void main() {
  final slot = TimeSlot(_at(11), _at(13));

  group('checkSlotBuffer', () {
    test('a breach within 4 h after the end is found', () {
      final c = _buffer(_rows(breaches: [_at(15)]), slot);
      expect(c.status, BufferStatus.breached);
      expect(c.breach!.time, _at(15));
      expect(c.breachBefore, isFalse);
    });

    test('both outer edges (−4 h and +4 h) are included', () {
      expect(_buffer(_rows(breaches: [_at(7)]), slot).status, BufferStatus.breached);
      expect(_buffer(_rows(breaches: [_at(17)]), slot).status, BufferStatus.breached);
    });

    test('breaches just outside the buffer are ignored', () {
      expect(_buffer(_rows(breaches: [_at(6, 50), _at(17, 10)]), slot).status, BufferStatus.clear);
    });

    test('a slot before the cutoff is not checked', () {
      expect(_buffer(_rows(breaches: [_at(9), _at(15)]), slot, cutoff: _at(14)).status, BufferStatus.clear);
    });

    test('a slot spanning the cutoff is checked after its end only', () {
      final rows = _rows(breaches: [_at(9)]);
      final c = _buffer(rows, slot, cutoff: _at(12));
      expect(c.status, BufferStatus.clear);
      expect(c.checkedBefore, isFalse);
      expect(_buffer(_rows(breaches: [_at(16)]), slot, cutoff: _at(12)).status, BufferStatus.breached);
    });

    test('missing data is reported as unverified, not clear', () {
      final rows = _rows()..removeWhere((r) => r.time == _at(8));
      final c = _buffer(rows, slot);
      expect(c.status, BufferStatus.unverified);
      expect(c.missingAt, _at(8));
      expect(_buffer(_rows(noValue: [_at(14)]), slot).status, BufferStatus.unverified);
    });
  });

  group('assessManagerDay', () {
    test('a clear day is Go at the start of work', () {
      final a = _assess(_rows());
      expect(a.decision, Decision.go);
      expect(a.workSlot!.start, _at(7));
      expect(a.buffer, isNull);
    });

    test('a breach near the first slot moves the task later in the day (Delay)', () {
      final a = _assess(_rows(breaches: [_at(10)]));
      expect(a.decision, Decision.delay);
      // The first start with 10:00 more than 4 h before it.
      expect(a.workSlot!.start, _at(14, 10));
      expect(a.buffer!.slot.start, _at(7));
      expect(a.buffer!.breach!.time, _at(10));
      // Texts show site time (UTC+1 in January): variable, value, limit, time.
      expect(whyText(a), startsWith('At 11:00, wind gusts is 15\u00A0m/\u2060s (limit <\u00A012\u00A0m/\u2060s), within 4 h after'));
      expect(dayReason(a), 'Wind gusts at 11:00, within 4 h');
    });

    test('a day without any slot clear 4 h either side is No-Go', () {
      final a = _assess(_rows(breaches: [_at(9), _at(15)]));
      expect(a.decision, Decision.noGo);
      expect(a.workSlot, isNull);
      expect(a.buffer!.status, BufferStatus.breached);
    });

    test('times before the cutoff get only the normal check', () {
      final a = _assess(_rows(breaches: [_at(10)]), cutoff: _at(20));
      expect(a.decision, Decision.go);
      expect(a.workSlot!.start, _at(7));
      expect(a.buffer, isNull);
    });

    test('a task spanning the cutoff is checked after its end only', () {
      // Slot 07:00–09:00, cutoff 08:00: the breach at 05:00 is ignored ...
      expect(_assess(_rows(breaches: [_at(5)]), cutoff: _at(8)).decision, Decision.go);
      // ... but one at 12:00 (3 h after the end) counts.
      expect(_assess(_rows(breaches: [_at(12)]), cutoff: _at(8)).decision, isNot(Decision.go));
    });

    test('missing buffer data keeps the verdict but warns', () {
      final a = _assess(_rows(noValue: [_at(12)]));
      expect(a.decision, Decision.go);
      expect(a.buffer!.status, BufferStatus.unverified);
      expect(bufferWarning(a.buffer!), contains('Could not verify'));
    });

    test('nearby area checks only the operation slot and can move the start later', () {
      final checkedSlots = <TimeSlot>[];
      final a = assessManagerDay(
        rows: _rows(),
        task: _task,
        site: _site,
        workStart: _at(8),
        workEnd: _at(17),
        required: const Duration(hours: 2),
        cutoff: _day,
        nearbyWeatherAllows: (slot) {
          checkedSlots.add(slot);
          return slot.start != _at(8);
        },
      );
      expect(a.decision, Decision.delay);
      expect(a.workSlot!.start, _at(8, 10));
      expect(checkedSlots, isNotEmpty);
      expect(checkedSlots.every((s) => !s.start.isBefore(_at(8)) && !s.end.isAfter(_at(17))), isTrue);
    });

    test('a regional breach across every candidate slot is reported as nearby-weather No-Go', () {
      final a = assessManagerDay(
        rows: _rows(),
        task: _task,
        site: _site,
        workStart: _at(8),
        workEnd: _at(17),
        required: const Duration(hours: 2),
        cutoff: _day,
        nearbyWeatherAllows: (_) => false,
      );
      expect(a.decision, Decision.noGo);
      expect(a.workSlot, isNull);
      expect(a.nearbyWeatherBlocked, isTrue);
      expect(whyText(a), contains('Nearby weather rules out every otherwise suitable slot'));
    });
  });

  test('checkTask regional predicate checks candidate operation slots only', () {
    final checkedSlots = <TimeSlot>[];
    final assessment = checkTask(
      rows: _rows(),
      task: _task,
      site: _site,
      plannedStart: _at(8),
      required: const Duration(hours: 2),
      periodEnd: _at(17),
      slotAllowed: (slot) {
        checkedSlots.add(slot);
        return slot.start != _at(8);
      },
    );

    expect(assessment.decision, Decision.delay);
    expect(assessment.workSlot!.start, _at(8, 10));
    expect(checkedSlots, isNotEmpty);
    expect(checkedSlots.every((s) => !s.start.isBefore(_at(8)) && !s.end.isAfter(_at(17))), isTrue);
  });

  test('temperature, humidity and icing limits are ignored in the buffer', () {
    final task = TaskRule(
      id: 'mixed',
      label: 'Mixed',
      role: Role.manager,
      window: const Duration(hours: 2),
      limits: [
        LimitRule(variable: 'wg_10m', op: Comparison.lt, threshold: 12, unit: 'm/s'),
        LimitRule(variable: 't_2m', op: Comparison.gt, threshold: -10, unit: '°C'),
        LimitRule(variable: 'r_50m', op: Comparison.lt, threshold: 95, unit: '%'),
        LimitRule(variable: 'ia_bld1', op: Comparison.lt, threshold: 0.1, unit: 'kg/m²'),
      ],
    );
    List<WeatherRow> rows({DateTime? cold, DateTime? gust}) => [
          for (var i = 0; i <= 24 * 6; i++)
            WeatherRow(time: _day.add(Duration(minutes: 10 * i)), values: {
              'wg_10m': _day.add(Duration(minutes: 10 * i)) == gust ? 15 : 5,
              't_2m': _day.add(Duration(minutes: 10 * i)) == cold ? -20 : 5,
              'r_50m': _day.add(Duration(minutes: 10 * i)) == cold ? 99 : 50,
              'ia_bld1': _day.add(Duration(minutes: 10 * i)) == cold ? 1 : 0,
            }),
        ];
    Assessment assess(List<WeatherRow> r) => assessManagerDay(
          rows: r,
          task: task,
          site: _site,
          workStart: _at(7),
          workEnd: _at(17),
          required: const Duration(hours: 2),
          cutoff: _day,
        );

    // Cold, humid and icy 1 h after the task: ignored, still Go at 07:00.
    final a = assess(rows(cold: _at(10)));
    expect(a.decision, Decision.go);
    expect(a.buffer, isNull);
    // During the task the normal check still applies.
    expect(assess(rows(cold: _at(8))).decision, isNot(Decision.go));
    // Gusts in the buffer still count.
    expect(assess(rows(gust: _at(10))).decision, Decision.delay);
  });

  test('firstMissingStep finds gaps', () {
    final rows = _rows()..removeWhere((r) => r.time == _at(20));
    final byTime = {for (final r in rows) r.time: r};
    expect(firstMissingStep(byTime, _at(10), _at(19)), isNull);
    expect(firstMissingStep(byTime, _at(10), _at(21)), _at(20));
  });
}
