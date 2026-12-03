import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:wedrigo/ai/assistant.dart';
import 'package:wedrigo/core/engine.dart';
import 'package:wedrigo/core/explain.dart';
import 'package:wedrigo/data/repositories.dart' show Profile;
import 'package:wedrigo/main.dart';
import 'package:wedrigo/state/app_state.dart';
import 'package:wedrigo/ui/screens/root_screen.dart';
import 'package:wedrigo/core/rules.dart';
import 'package:wedrigo/core/weather.dart';

const site = Site(id: 'test', label: 'Test', lat: 52.27, lon: 8.444);

const gustTask = TaskRule(
  id: 'repair',
  label: 'Repair',
  role: Role.technician,
  window: Duration(hours: 1),
  limits: [LimitRule(variable: 'wg_10m', op: Comparison.lt, threshold: 12, unit: 'm/s')],
);

final day = DateTime.utc(2025, 1, 1);

/// Rows every 10 minutes from 08:00, one gust value per step.
List<WeatherRow> gusts(List<double> values) => [
      for (var i = 0; i < values.length; i++)
        WeatherRow(
          time: day.add(Duration(hours: 8, minutes: 10 * i)),
          values: {'wg_10m': values[i]},
        ),
    ];

Assessment assess(List<WeatherRow> rows, {int startMinutes = 0, TaskRule task = gustTask}) {
  final start = day.add(Duration(hours: 8, minutes: startMinutes));
  return assessTask(
    rows: rows,
    task: task,
    site: site,
    plannedStart: start,
    required: task.window!,
    periodEnd: rows.last.time.add(forecastStep),
  );
}

void main() {
  group('assessTask', () {
    test('Go when every limit holds for the whole planned window', () {
      final a = assess(gusts(List.filled(12, 5)));
      expect(a.decision, Decision.go);
      expect(a.workSlot!.start, day.add(const Duration(hours: 8)));
      expect(a.workSlot!.duration, const Duration(hours: 1));
      expect(a.caution, isFalse);
    });

    test('Delay points to the first later continuous window', () {
      final a = assess(gusts([5, 15, ...List.filled(8, 5)]));
      expect(a.decision, Decision.delay);
      expect(a.workSlot!.start, day.add(const Duration(hours: 8, minutes: 20)));
      expect(a.plannedBreach!.time, day.add(const Duration(hours: 8, minutes: 10)));
    });

    test('a window before the planned start does not count', () {
      final rows = gusts([...List.filled(6, 5), ...List.filled(6, 15)]);
      expect(assess(rows, startMinutes: 30).decision, Decision.noGo);
    });

    test('windows cannot be split around a breach', () {
      final rows = gusts([5, 5, 5, 15, 5, 5, 5, 15]);
      final a = assess(rows);
      expect(a.decision, Decision.noGo);
      expect(a.breachTime.single.value, const Duration(minutes: 20));
    });

    test('a value close to the limit keeps Go and sets caution', () {
      final a = assess(gusts([5, 11.5, 5, 5, 5, 5]));
      expect(a.decision, Decision.go);
      expect(a.caution, isTrue);
      expect(a.tightMargins.single.worstValue, 11.5);
      expect(templateExplanation(a), contains('Tight margin'));
    });

    test('climb-down time counts back from the end of the window', () {
      final a = assess(gusts([...List.filled(8, 5), 15]));
      expect(a.decision, Decision.go);
      expect(a.suitableWindow!.end, day.add(const Duration(hours: 9, minutes: 20)));
      expect(
        a.climbDownBy(const Duration(minutes: 20)),
        day.add(const Duration(hours: 9)),
      );
      expect(assess(gusts(List.filled(8, 5))).climbDownBy(const Duration(minutes: 20)), isNull);
    });

    test('a missing value is a breach, not a pass', () {
      final rows = gusts(List.filled(6, 5));
      rows[2] = WeatherRow(time: rows[2].time, values: const {});
      expect(assess(rows).decision, Decision.noGo);
    });
  });

  test('planDay never gives one crew two jobs at once', () {
    const other = TaskRule(
      id: 'inspect',
      label: 'Inspect',
      role: Role.technician,
      window: Duration(hours: 1),
      limits: [LimitRule(variable: 'wg_10m', op: Comparison.lt, threshold: 20)],
    );
    final plan = planDay(
      rows: gusts(List.filled(18, 5)),
      jobs: const [PlanJob(gustTask, 'Crew A'), PlanJob(other, 'crew a '), PlanJob(other, 'B')],
      workStart: day.add(const Duration(hours: 8)),
      workEnd: day.add(const Duration(hours: 11)),
    );
    expect(plan[0].slot!.start, day.add(const Duration(hours: 8)));
    expect(plan[1].slot!.start, day.add(const Duration(hours: 9)));
    expect(plan[2].slot!.start, day.add(const Duration(hours: 8)));
  });

  group('parseThresholdsCsv', () {
    const header = 'task_id,role,task,window_hours,variable,operator,threshold,unit';

    test('groups limit rows by task and keeps notes', () {
      final parsed = parseThresholdsCsv('''
# Example limits
$header
access,manager,Site access,period,wg_10m,<,15,m/s
repair,technician,Repair,3,wg_10m,<,12,m/s
repair,technician,Repair,3,t_2m,>,-5,°C
''');
      expect(parsed.notes, ['Example limits']);
      expect(parsed.tasks['access']!.coversWorkingPeriod, isTrue);
      expect(parsed.tasks['repair']!.window, const Duration(hours: 3));
      expect(parsed.tasks['repair']!.limits.last.isSatisfied(-4), isTrue);
      expect(parsed.tasks['repair']!.limits.last.isSatisfied(-5), isFalse);
    });

    test('reports the line of a bad operator', () {
      expect(
        () => parseThresholdsCsv('$header\nrepair,technician,Repair,3,wg_10m,=<,12,m/s'),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('line 2'))),
      );
    });
  });

  test('tp_1h sums the last hour of 10-minute precipitation', () {
    final rows = [
      for (var i = 0; i < 8; i++)
        WeatherRow(time: day.add(Duration(minutes: 10 * i)), values: {'tp': 0.5}),
    ];
    final derived = withDerivedVariables(rows, {'tp_1h'});
    expect(derived[0].values['tp_1h'], 0.5);
    expect(derived[5].values['tp_1h'], 3.0);
    expect(derived[7].values['tp_1h'], 3.0);
  });

  test('keepsDecision rejects a reply that changes the decision', () {
    expect(keepsDecision('Go: wind stays below the limit.', Decision.go), isTrue);
    expect(keepsDecision('This is a No-Go today.', Decision.go), isFalse);
    expect(keepsDecision('No-Go: no 3 h window.', Decision.noGo), isTrue);
    expect(keepsDecision('Go ahead at 10:00.', Decision.noGo), isFalse);
    expect(keepsDecision('Delay the start to 10:20 UTC.', Decision.delay), isTrue);
  });

  test('crew alerts fit one SMS and differ by role', () {
    for (final a in [
      assess(gusts(List.filled(12, 5))),
      assess(gusts([5, 15, ...List.filled(8, 5)])),
      assess(gusts(List.filled(8, 15))),
    ]) {
      final tech = alertText(a, climbDown: const Duration(minutes: 20));
      final manager = alertText(a, audience: Role.manager);
      expect(tech.length, lessThanOrEqualTo(160));
      expect(manager.length, lessThanOrEqualTo(160));
      expect(tech, isNot(manager));
    }
    final delay = assess(gusts([5, 15, ...List.filled(8, 5)]));
    expect(alertText(delay, audience: Role.manager), contains('Reschedule'));
    expect(alertText(delay), contains('wind gusts'));
  });

  group('sites CSV date range', () {
    test('reads first_day and last_day and clamps days into them', () {
      final sites = parseSitesCsv('''
id,label,lat,lon,first_day,last_day
a,A,52.27,8.444,2025-01-01,2025-12-31
b,B,52.5,9.0,,
''');
      final a = sites['a']!;
      expect(a.defaultDay, DateTime.utc(2025, 1, 1));
      expect(a.clampDay(DateTime.utc(2026, 3, 1)), DateTime.utc(2025, 12, 31));
      expect(sites['b']!.firstDay, isNull);
      expect(sites['b']!.pickerFirst.isBefore(sites['b']!.pickerLast), isTrue);
    });

    test('older files without the date columns still load', () {
      expect(parseSitesCsv('id,label,lat,lon\na,A,1,2')['a']!.lastDay, isNull);
    });

    test('rejects last_day before first_day', () {
      expect(
        () => parseSitesCsv('id,label,lat,lon,first_day,last_day\na,A,1,2,2025-02-01,2025-01-01'),
        throwsFormatException,
      );
    });
  });

  group('heat index', () {
    test('humidity from dew point', () {
      expect(relativeHumidity(20, 20), closeTo(100, 0.01));
      expect(relativeHumidity(30, 10), closeTo(29, 1));
    });

    test('follows air temperature when cool and rises in humid heat', () {
      expect(heatIndex(15, 50), closeTo(15, 1.5));
      expect(heatIndex(32, 70), closeTo(40.6, 0.5));
    });

    test('is derived from t_2m and d_2m', () {
      final rows = withDerivedVariables([
        WeatherRow(time: day, values: const {'t_2m': 32, 'd_2m': 26}),
      ], {'heat_index'});
      expect(rows.single.values['heat_index'], greaterThan(32));
      expect(apiVariablesFor({'heat_index', 'tp_1h', 'wg_10m'}), {'t_2m', 'd_2m', 'tp', 'wg_10m'});
    });
  });

  test('a variable the API does not return is reported by name', () async {
    final client = MockClient((request) async => http.Response(
          '{"data":[{"variables":[{"name":"wg_10m","series":[{"date":"2025-01-01T08:00:00Z","value":5}]}]}]}',
          200,
        ));
    expect(
      () => fetchForecast(
        site: site,
        from: day.add(const Duration(hours: 8)),
        to: day.add(const Duration(hours: 9)),
        variables: {'wg_10m', 'hi_wrong'},
        client: client,
      ),
      throwsA(isA<NoForecastData>().having((e) => e.message, 'message', contains('hi_wrong'))),
    );
  });

  group('what-if answers', () {
    final a = assess(gusts(List.filled(12, 5)));
    DayOutlook outlookDay(int offset, {TimeSlot? slot}) {
      final d = day.add(Duration(days: offset));
      return DayOutlook(d, d.add(const Duration(hours: 8)), slot);
    }

    TimeSlot at(int offset, int hour) {
      final start = day.add(Duration(days: offset, hours: hour));
      return TimeSlot(start, start.add(const Duration(hours: 1)));
    }

    // 1 Jan 2025 is a Wednesday.
    final outlook = [
      outlookDay(0, slot: at(0, 8)),
      outlookDay(1),
      outlookDay(2, slot: at(2, 11)),
      outlookDay(3, slot: at(3, 8)),
    ];

    test('a day with no window is a No, never left to the model', () {
      final text = whatIfAnswer('Can I move this to Thursday?', a, outlook)!;
      expect(text, startsWith('No.'));
      expect(text, contains('Thu 2 Jan'));
    });

    test('a later slot on the asked day is given with its time', () {
      final text = whatIfAnswer('What about Friday?', a, outlook)!;
      // Times are in UTC, like the organisers' working hours.
      expect(text, startsWith('Not at 08:00 UTC'));
      expect(text, contains('11:00 – 12:00 UTC'));
    });

    test('the last named day is the target, and dates work', () {
      expect(whatIfAnswer('Move from Wednesday to Saturday?', a, outlook), startsWith('Yes.'));
      expect(whatIfAnswer('Can we do it on 3 Jan?', a, outlook), contains('Fri 3 Jan'));
      expect(whatIfAnswer('And 20 Jan?', a, outlook), contains('cannot be checked'));
      expect(whatIfAnswer('tomorrow?', a, outlook), contains('Thu 2 Jan'));
    });

    test('earliest window questions use the first suitable day', () {
      expect(whatIfAnswer('What is the earliest window?', a, outlook), contains('Wed 1 Jan'));
    });

    test('other questions go to the model', () {
      expect(whatIfAnswer('Why is the wind a problem?', a, outlook), isNull);
    });

    test('computed answers come back without the AI', () async {
      final answer = await answerQuestion('Thursday?', a, outlook: outlook);
      expect(answer.source, AiSource.rules);
      expect(answer.text, startsWith('No.'));
    });
  });

  test('AI replies must only use times and days from the facts', () {
    const facts = '{"work_slot_utc":"08:00–11:00 UTC","day":"Thu 2 Jan"}';
    expect(isGrounded('Work 8:00 to 11:00 UTC on Thursday.', facts), isTrue);
    expect(isGrounded('Work from 09:30 UTC.', facts), isFalse);
    expect(isGrounded('Try Friday instead.', facts), isFalse);
    expect(keepsFacts('Go: work 08:00–11:00 UTC.', 'Go: Arbeit 08:00–11:00 UTC.'), isTrue);
    expect(keepsFacts('Go: work 08:00–11:00 UTC.', 'Go: Arbeit 09:00–11:00 UTC.'), isFalse);
    expect(keepsFacts('Delay: start 10:20 UTC.', 'Go: Start 10:20 UTC.'), isFalse);
  });

  testWidgets('first start opens the setup', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _startApp(tester);
    expect(find.text('Welcome to WeDriGo'), findsOneWidget);
    await _stopApp(tester);
  });

  testWidgets('with a profile the app opens on the Plan tab', (tester) async {
    SharedPreferences.setMockInitialValues({'profile': jsonEncode(Profile.demo.toJson())});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _startApp(tester);
    expect(find.text('WeDriGo'), findsOneWidget);
    expect(find.byKey(const ValueKey('check-button')), findsOneWidget);
    expect(find.text('My jobs'), findsOneWidget);
    // No developer bar unless developer mode is on.
    expect(find.byKey(const ValueKey('developer-role-bar')), findsNothing);

    // Describe hides the form and its Check button.
    await tester.tap(find.text('Describe'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('describe-field')), findsOneWidget);
    expect(find.byKey(const ValueKey('check-button')), findsNothing);
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('check-button')), findsOneWidget);
    await _stopApp(tester);
  });

  testWidgets('developer mode: the bar switches role on every screen', (tester) async {
    SharedPreferences.setMockInitialValues({
      'profile': jsonEncode(Profile.demo.toJson()),
      'developer_mode': true,
    });
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _startApp(tester);
    expect(find.byKey(const ValueKey('developer-role-bar')), findsOneWidget);
    expect(find.text('Schedule'), findsNothing);
    await tester.runAsync(() async {
      await tester.tap(find.text('Site manager'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    expect(find.text('Schedule'), findsOneWidget);
    expect(find.text('Technicians'), findsWidgets);
    await _stopApp(tester);
  });
}

/// Starts the app and waits for it to load its files (real I/O).
Future<void> _startApp(WidgetTester tester) async {
  // Cached asset loads from an earlier test never finish in this one.
  rootBundle.clear();
  await tester.pumpWidget(const WeDriGoApp());
  for (var i = 0; i < 50 && find.byType(RootScreen).evaluate().isEmpty; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

/// Stops the app's 5-second ticker so a widget test can end.
Future<void> _stopApp(WidgetTester tester) async {
  final app = Provider.of<AppState>(tester.element(find.byType(RootScreen)), listen: false);
  await tester.pumpWidget(const SizedBox());
  app.dispose();
}
