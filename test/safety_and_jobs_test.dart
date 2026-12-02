import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:wedrigo/core/engine.dart';
import 'package:wedrigo/core/explain.dart';
import 'package:wedrigo/data/control_room.dart';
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
      expect(extra.valueIn({'ws_10m': 6.2}), closeTo(10.24, 0.01));
      expect(lift.variables, {'ws_10m', 'wg_10m'});
    });

    test('turns an organiser Go into a No-Go, and says why', () {
      final a = safe(rows(List.filled(12, {'ws_10m': 7.5, 'wg_10m': 10.0})), lift);
      expect(a.organiserDecision, Decision.go);
      expect(a.decision, Decision.noGo);
      expect(a.tightened, isTrue);
      expect(a.tightenedBy.single, contains('gust at 50 m hook height'));
      expect(describeTightening(a), contains('organiser rule (Go)'));
    });

    test('keeps the Go when the hook gust is fine', () {
      final a = safe(rows(List.filled(12, {'ws_10m': 5.0, 'wg_10m': 8.0})), lift);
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
      expect(templateExplanation(a), contains('must be down by 10:00 UTC'));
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

    Future<JobStore> started() async {
      final store = JobStore();
      final a = assessWithSafety(
        rows: good,
        task: job,
        site: site,
        plannedStart: eight,
        required: job.window!,
        periodEnd: good.last.time.add(forecastStep),
        descent: const Duration(minutes: 20),
      );
      await store.checkIn(a, snapshot, crew: 'Crew B');
      return store;
    }

    test('a job is due down at work end plus descent, not when the weather breaks', () async {
      SharedPreferences.setMockInitialValues({});
      final store = JobStore();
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
      expect(a.mustBeDownBy, eight.add(const Duration(hours: 5)));
      await store.checkIn(a, snapshot, crew: 'Crew B');
      expect(store.activeJobs.single.mustBeDownBy, eight.add(const Duration(hours: 3, minutes: 20)));
    });

    test('check-in starts the demo clock at the work start', () async {
      final store = await started();
      expect(store.now, eight);
      expect(store.activeJobs.single.mustBeDownBy, eight.add(const Duration(hours: 3, minutes: 20)));
      expect(store.events.first.channel, AlertChannel.checkIn);
    });

    test('the phone raises the climb-down alarm itself, and the supervisor gets the overdue alarm', () async {
      final store = await started();
      await store.setPhoneOnline(false);
      await store.advance(const Duration(hours: 3));
      expect(store.events.any((e) => e.channel == AlertChannel.local), isTrue);
      expect(store.activeJobs.single.statusAt(store.now), JobStatus.climbDown);
      await store.advance(const Duration(minutes: 40));
      expect(store.events.first.channel, AlertChannel.overdue);
      expect(store.activeJobs.single.statusAt(store.now), JobStatus.overdue);
      expect(store.smsCount, 0);
    });

    test('a worse forecast goes by push when the phone has data', () async {
      final store = await started();
      final storm = addSyntheticStorm(good, eight.add(const Duration(minutes: 40)));
      final r = await store.applyForecastRun(rowsFor: (_) => storm, taskFor: (_) => job);
      expect(r.worse, 1);
      expect(r.push, 1);
      expect(r.sms, 0);
      expect(store.activeJobs.single.mustBeDownBy, eight.add(const Duration(minutes: 40)));
      expect(store.smsCostUsd, 0);
    });

    test('offline: the update waits, then goes by SMS, then escalates without an OK', () async {
      final store = await started();
      await store.setPhoneOnline(false);
      final storm = addSyntheticStorm(good, eight.add(const Duration(hours: 2)));
      final r = await store.applyForecastRun(rowsFor: (_) => storm, taskFor: (_) => job);
      expect(r.sms, 0);
      expect(store.activeJobs.single.pendingUpdate, isNotNull);

      await store.advance(const Duration(minutes: 40));
      expect(store.smsCount, 1);
      expect(store.smsCostUsd, closeTo(smsPriceUsd, 1e-9));
      expect(store.events.firstWhere((e) => e.channel == AlertChannel.sms).text.length,
          lessThanOrEqualTo(180));

      await store.advance(const Duration(minutes: 10));
      expect(store.events.any((e) => e.channel == AlertChannel.escalation), isTrue);
    });

    test('a reply OK stops the escalation', () async {
      final store = await started();
      await store.setPhoneOnline(false);
      final storm = addSyntheticStorm(good, eight.add(const Duration(minutes: 30)));
      await store.applyForecastRun(rowsFor: (_) => storm, taskFor: (_) => job);
      expect(store.smsCount, 1);
      await store.acknowledge(store.activeJobs.single.id);
      await store.advance(const Duration(minutes: 10));
      expect(store.events.any((e) => e.channel == AlertChannel.escalation), isFalse);
    });

    test('an offline update is pushed when the phone reconnects in time', () async {
      final store = await started();
      await store.setPhoneOnline(false);
      final storm = addSyntheticStorm(good, eight.add(const Duration(hours: 2)));
      await store.applyForecastRun(rowsFor: (_) => storm, taskFor: (_) => job);
      await store.advance(const Duration(minutes: 10));
      await store.setPhoneOnline(true);
      expect(store.smsCount, 0);
      expect(store.events.first.text, startsWith('Delivered on reconnect'));
    });

    test('a forecast that stays good sends nothing, and checked-out crews are not re-checked', () async {
      final store = await started();
      var r = await store.applyForecastRun(rowsFor: (_) => good, taskFor: (_) => job);
      expect(r.worse, 0);
      await store.checkOut(store.jobs.single.id);
      final storm = addSyntheticStorm(good, eight);
      r = await store.applyForecastRun(rowsFor: (_) => storm, taskFor: (_) => job);
      expect(r.checked, 0);
      expect(store.smsCount + store.pushCount, 0);
    });
  });

  test('SMS pull finds the site and task', () {
    final rules = RuleSet(
      tasks: {'blade_delamination_repair': repair, 'crane_operation': crane},
      sites: {'osnabrueck': const Site(id: 'osnabrueck', label: 'Osnabrück', lat: 52.27, lon: 8.444)},
      notes: const [],
      fingerprint: 'x',
    );
    final r = parseSmsPull('WDG osnabrueck crane', rules)!;
    expect(r.task.id, 'crane_operation');
    expect(r.site.id, 'osnabrueck');
    expect(parseSmsPull('hello', rules), isNull);
    expect(parseSmsPull('wdg blade repair', rules)!.task, repair);
  });
}
