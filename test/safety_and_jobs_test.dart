import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:wedrigo/core/engine.dart';
import 'package:wedrigo/core/explain.dart';
import 'package:wedrigo/data/control_room.dart';
import 'package:wedrigo/data/demo_clock.dart';
import 'package:wedrigo/data/repositories.dart' show LocalControlRoomRepository;
import 'package:wedrigo/core/rules.dart';
import 'package:wedrigo/core/weather.dart';

const site = Site(id: 'test', label: 'Test', lat: 52.27, lon: 8.444);
final day = DateTime.utc(2025, 1, 1);
final eight = day.add(const Duration(hours: 8));

const crane = TaskRule(
  id: 'crane_operation',
  label: 'Crane operation',
  role: Role.manager,
  window: Duration(hours: 1),
  limits: [
    LimitRule(variable: 'ws_10m', op: Comparison.lt, threshold: 9, unit: 'm/s'),
    LimitRule(variable: 'wg_10m', op: Comparison.lt, threshold: 12, unit: 'm/s'),
  ],
);

const repair = TaskRule(
  id: 'repair',
  label: 'Blade repair',
  role: Role.technician,
  window: Duration(hours: 1),
  limits: [LimitRule(variable: 'wg_10m', op: Comparison.lt, threshold: 12, unit: 'm/s')],
);

/// Rows every 10 minutes from 08:00 on [start] with the given values.
List<WeatherRow> rows(List<Map<String, double>> values, {DateTime? start}) => [
      for (var i = 0; i < values.length; i++)
        WeatherRow(
          time: (start ?? eight).add(Duration(minutes: 10 * i)),
          values: values[i],
        ),
    ];

Assessment safe(List<WeatherRow> r, TaskRule task, {Duration descent = Duration.zero}) =>
    assessWithSafety(
      rows: r,
      task: task,
      site: site,
      plannedStart: eight,
      required: task.window!,
      periodEnd: r.last.time.add(forecastStep),
      descent: descent,
    );

void main() {
  group('gust at hook height', () {
    final lift = crane.withSettings(const TaskSettings(liftHeightM: 50, chartGustLimit: 12));

    test('uses the EN 13000 / FEM 5.016 gust factor', () {
      expect(hookGustFactor(50), closeTo(1.652, 0.001));
      expect(hookGustFactor(10), closeTo(1.4, 0.0001));
      final extra = lift.limits.last;
      expect(extra.extra, isTrue);
      expect(extra.label, 'Gust at 50 m hook height');
      // Worked out from the 100 m mean wind (the official limits have no 10 m wind).
      expect(extra.valueIn({'ws_100m': 6.2}), closeTo(6.2 * hookGustFactorFrom100m(50), 0.01));
      expect(extra.valueIn({'ws_10m': 6.2}), isNull);
      expect(lift.variables, {'ws_10m', 'wg_10m', hookGustSource});
    });

    test('turns an organiser Go into a No-Go, and says why', () {
      // 10.5 m/s at 100 m is about 12.6 m/s at the 50 m hook: over 12.
      final a = safe(rows(List.filled(12, {'ws_10m': 7.5, 'wg_10m': 10.0, 'ws_100m': 10.5})), lift);
      expect(a.organiserDecision, Decision.go);
      expect(a.decision, Decision.noGo);
      expect(a.tightened, isTrue);
      expect(a.tightenedBy.single, contains('gust at 50 m hook height'));
      expect(describeTightening(a), contains('organiser rule (Go)'));
    });

    test('keeps the Go when the hook gust is fine', () {
      final a = safe(rows(List.filled(12, {'ws_10m': 5.0, 'wg_10m': 8.0, 'ws_100m': 5.0})), lift);
      expect(a.decision, Decision.go);
      expect(a.tightened, isFalse);
    });

    test('the organiser rule drops the extra check', () {
      expect(lift.organiserRule.limits, hasLength(2));
      expect(lift.organiserRule.hasExtraChecks, isFalse);
    });
  });

  group('time to get down', () {
    // Good for 1 h 10 min from 08:00, then gusts.
    final r = rows([...List.filled(7, {'wg_10m': 5.0}), ...List.filled(6, {'wg_10m': 15.0})]);

    test('a window too short for work plus descent is no longer a Go', () {
      final a = safe(r, repair, descent: const Duration(minutes: 20));
      expect(a.organiserDecision, Decision.go);
      expect(a.decision, Decision.noGo);
      expect(a.tightenedBy.single, '20 min to get down');
    });

    test('gives the latest safe start and must-be-down-by', () {
      final long = rows([...List.filled(12, {'wg_10m': 5.0}), ...List.filled(3, {'wg_10m': 15.0})]);
      final a = safe(long, repair, descent: const Duration(minutes: 20));
      expect(a.decision, Decision.go);
      expect(a.mustBeDownBy, eight.add(const Duration(hours: 2)));
      expect(a.latestSafeStart, eight.add(const Duration(minutes: 40)));
      // Site-local time: 10:00 UTC is 11:00 in Germany in January.
      expect(templateExplanation(a), contains('must be down by 11:00'));
    });

    test('rope suspension is shown against its cap', () {
      final rope = repair.withSettings(const TaskSettings(maxSuspension: Duration(hours: 4)));
      final a = safe(rows(List.filled(12, {'wg_10m': 5.0})), rope, descent: const Duration(minutes: 20));
      expect(a.suspension!.used, const Duration(hours: 1, minutes: 20));
      expect(a.suspension!.cap, const Duration(hours: 4));
    });
  });

  group('lead-time margin', () {
    test('day 1 has none, then 0.9 and 0.8', () {
      expect([for (var d = 0; d < 7; d++) managerAlpha(d)], [1, 0.9, 0.9, 0.8, 0.8, 0.8, 0.8]);
    });

    test('a day that passes only without the margin is a Tentative Go', () {
      final windy = [
        for (var i = 0; i < 6 * 24 * 5; i++)
          WeatherRow(time: day.add(Duration(minutes: 10 * i)), values: const {'wg_10m': 10.5}),
      ];
      final outlook = dayOutlook(
        rows: windy,
        task: repair,
        firstDay: day,
        days: 5,
        startOffset: const Duration(hours: 8),
        endOffset: const Duration(hours: 16),
        required: const Duration(hours: 1),
        alphaForDay: managerAlpha,
      );
      expect(outlook.first.tentative, isFalse);
      expect(outlook[1].tentative, isFalse); // 10.5 < 12 × 0.9
      expect(outlook[3].tentative, isTrue); // 10.5 >= 12 × 0.8
      expect(outlook[3].earliest, isNotNull);
      expect(describeDayOutlook(outlook[3]), contains('tentative'));
    });

    test('only wind limits get the margin', () {
      const lightning = LimitRule(variable: 'lpi', op: Comparison.lt, threshold: 5);
      expect(lightning.effectiveThreshold(0.8), 5);
      const gust = LimitRule(variable: 'wg_10m', op: Comparison.lt, threshold: 10);
      expect(gust.effectiveThreshold(0.8), 8);
    });
  });

  test('task settings CSV', () {
    final s = parseTaskSettingsCsv('''
# note
task_id,lift_height_m,chart_gust_limit_ms,max_suspension_hours
crane_operation,50,12,
blade_delamination_repair,,,4
''');
    expect(s['crane_operation']!.liftHeightM, 50);
    expect(s['crane_operation']!.maxSuspension, isNull);
    expect(s['blade_delamination_repair']!.maxSuspension, const Duration(hours: 4));
  });

  test('the bundled demo forecast covers January 2025 at Osnabrück', () {
    final snapshot = parseBundledForecast(
      File('assets/demo_forecast.json').readAsStringSync(),
      {'tp_1h', 'heat_index', 'ws_10m'},
    );
    expect(snapshot.bundled, isTrue);
    expect(snapshot.sourceLabel, 'Bundled demo copy');
    expect(snapshot.covers('osnabrueck', day, DateTime.utc(2025, 1, 31), {'ws_10m', 'tp_1h'}), isTrue);
    expect(snapshot.rows[10].values['heat_index'], isNotNull);
  });

  group('check-in and control room', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    final good = rows(List.filled(36, {'wg_10m': 5.0, 'lpi': 0.0}));
    const job = TaskRule(
      id: 'repair',
      label: 'Blade repair',
      role: Role.technician,
      window: Duration(hours: 3),
      limits: [
        LimitRule(variable: 'wg_10m', op: Comparison.lt, threshold: 12, unit: 'm/s'),
        LimitRule(variable: 'lpi', op: Comparison.lt, threshold: 5, unit: '%'),
      ],
    );
    final snapshot = ForecastSnapshot(
      siteId: site.id,
      from: eight,
      to: good.last.time,
      fetchedAt: DateTime.now().toUtc(),
      rows: good,
    );

    /// A control room whose demo clock is just before the work, with one
    /// technician checked in for 08:00–11:00 (20 min to get down).
    Future<ControlRoom> started() async {
      final clock = DemoClock()..jumpTo(eight.subtract(const Duration(minutes: 10)));
      final room = ControlRoom(clock, LocalControlRoomRepository());
      final a = assessWithSafety(
        rows: good,
        task: job,
        site: site,
        plannedStart: eight,
        required: job.window!,
        periodEnd: good.last.time.add(forecastStep),
        descent: const Duration(minutes: 20),
      );
      await room.checkIn(a, snapshot, technician: 'Alex', descent: const Duration(minutes: 20));
      return room;
    }

    CheckIn only(ControlRoom room) => room.active.single;

    test('a task is due down at the end of its work slot, not when the weather breaks', () async {
      final long = rows([...List.filled(30, {'wg_10m': 5.0, 'lpi': 0.0}), ...List.filled(6, {'wg_10m': 15.0, 'lpi': 0.0})]);
      final a = assessWithSafety(
        rows: long,
        task: job,
        site: site,
        plannedStart: eight,
        required: job.window!,
        periodEnd: long.last.time.add(forecastStep),
        descent: const Duration(minutes: 20),
      );
      final clock = DemoClock()..jumpTo(eight.subtract(const Duration(minutes: 10)));
      final room = ControlRoom(clock, LocalControlRoomRepository());
      await room.checkIn(a, snapshot, technician: 'Alex', descent: const Duration(minutes: 20));
      expect(only(room).mustBeDownBy, eight.add(const Duration(hours: 3)));
      expect(only(room).climbDownAt, eight.add(const Duration(hours: 2, minutes: 40)));
    });

    test('check-in moves the demo clock to the work start', () async {
      final room = await started();
      expect(room.now.difference(eight).inMinutes, 0);
      expect(only(room).mustBeDownBy, eight.add(const Duration(hours: 3)));
      expect(room.events.first.channel, AlertChannel.checkIn);
    });

    test('the phone rings the climb-down alarm itself, then escalation and overdue', () async {
      final room = await started();
      await room.setPhoneOnline(false);
      await room.advanceClock(const Duration(hours: 2, minutes: 41));
      expect(room.events.any((e) => e.channel == AlertChannel.local), isTrue);
      expect(only(room).statusAt(room.now), TechnicianStatus.ok);
      await room.advanceClock(const Duration(minutes: 5));
      expect(room.events.any((e) => e.channel == AlertChannel.escalation), isTrue);
      expect(only(room).statusAt(room.now), TechnicianStatus.noReply);
      await room.advanceClock(const Duration(minutes: 30));
      expect(room.events.first.channel, AlertChannel.overdue);
      expect(only(room).statusAt(room.now), TechnicianStatus.overdue);
      expect(room.smsCount, 0);
    });

    test('a worse forecast goes by push when the phone has data', () async {
      final room = await started();
      final storm = addSyntheticStorm(good, eight.add(const Duration(minutes: 40)));
      final r = await room.applyForecastRun(rowsFor: (_) => storm, taskFor: (_) => job);
      expect(r.worse, 1);
      expect(room.pushCount, 1);
      expect(room.smsCount, 0);
      expect(only(room).mustBeDownBy, eight.add(const Duration(minutes: 40)));
      expect(room.smsCostUsd, 0);
    });

    test('offline: the update waits, then goes by SMS, then escalates without an OK', () async {
      final room = await started();
      await room.setPhoneOnline(false);
      final storm = addSyntheticStorm(good, eight.add(const Duration(hours: 2)));
      await room.applyForecastRun(rowsFor: (_) => storm, taskFor: (_) => job);
      expect(room.smsCount, 0);
      expect(only(room).pendingUpdate, isNotNull);

      await room.advanceClock(const Duration(minutes: 40));
      expect(room.smsCount, 1);
      expect(room.smsCostUsd, closeTo(smsPriceUsd, 1e-9));
      expect(only(room).smsText!.length, lessThanOrEqualTo(160));

      await room.advanceClock(const Duration(minutes: 10));
      expect(room.events.any((e) => e.channel == AlertChannel.escalation), isTrue);
    });

    test('a reply OK stops the escalation', () async {
      final room = await started();
      await room.setPhoneOnline(false);
      final storm = addSyntheticStorm(good, eight.add(const Duration(minutes: 30)));
      await room.applyForecastRun(rowsFor: (_) => storm, taskFor: (_) => job);
      await room.advanceClock(const Duration(minutes: 31));
      expect(room.smsCount, 1);
      await room.replySms(only(room).id);
      await room.advanceClock(const Duration(minutes: 10));
      expect(room.events.any((e) => e.channel == AlertChannel.escalation), isFalse);
      expect(only(room).statusAt(room.now), TechnicianStatus.climbingDown);
    });

    test('an offline update is pushed when the phone reconnects in time', () async {
      final room = await started();
      await room.setPhoneOnline(false);
      final storm = addSyntheticStorm(good, eight.add(const Duration(hours: 2)));
      await room.applyForecastRun(rowsFor: (_) => storm, taskFor: (_) => job);
      await room.advanceClock(const Duration(minutes: 10));
      await room.setPhoneOnline(true);
      expect(room.smsCount, 0);
      expect(room.events.any((e) => e.text.startsWith('Delivered on reconnect')), isTrue);
    });

    test('a forecast that stays good sends nothing, and checked-out tasks are not re-checked', () async {
      final room = await started();
      var r = await room.applyForecastRun(rowsFor: (_) => good, taskFor: (_) => job);
      expect(r.worse, 0);
      await room.checkOut(only(room).id);
      final storm = addSyntheticStorm(good, eight);
      r = await room.applyForecastRun(rowsFor: (_) => storm, taskFor: (_) => job);
      expect(r.checked, 0);
      expect(room.smsCount + room.pushCount, 0);
    });
  });
}
