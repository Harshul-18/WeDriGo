// The safety loop after "Start task": check-in, the climb-down alarm,
// escalation, overdue, and forecast updates by push or SMS.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:wedrigo/core/engine.dart';
import 'package:wedrigo/core/rules.dart';
import 'package:wedrigo/core/weather.dart';
import 'package:wedrigo/data/control_room.dart';
import 'package:wedrigo/data/demo_clock.dart';
import 'package:wedrigo/data/repositories.dart';

const site = Site(id: 'test', label: 'Test', lat: 52.27, lon: 8.444);
final day = DateTime.utc(2025, 1, 1);
final eight = day.add(const Duration(hours: 8));
const descent = Duration(minutes: 20);

const repair = TaskRule(
  id: 'repair',
  label: 'Blade repair',
  role: Role.technician,
  window: Duration(hours: 3),
  limits: [
    LimitRule(variable: 'wg_10m', op: Comparison.lt, threshold: 12, unit: 'm/s'),
    LimitRule(variable: 'lpi', op: Comparison.lt, threshold: 5, unit: '%'),
  ],
);

/// Rows every 10 minutes from 08:00 with the given values.
List<WeatherRow> rows(List<Map<String, double>> values) => [
      for (var i = 0; i < values.length; i++)
        WeatherRow(time: eight.add(Duration(minutes: 10 * i)), values: values[i]),
    ];

final good = rows(List.filled(36, {'wg_10m': 5.0, 'lpi': 0.0}));

Assessment assess(List<WeatherRow> r) => assessTask(
      rows: r,
      task: repair,
      site: site,
      plannedStart: eight,
      required: repair.window!,
      periodEnd: r.last.time.add(forecastStep),
      descent: descent,
    );

final snapshot = ForecastSnapshot(
  siteId: site.id,
  from: eight,
  to: good.last.time,
  fetchedAt: DateTime.utc(2025, 1, 1, 7),
  rows: good,
);

/// A control room with one crew on the job from 08:00.
Future<(ControlRoom, CheckIn)> started() async {
  SharedPreferences.setMockInitialValues({});
  final clock = DemoClock()..jumpTo(eight.subtract(const Duration(minutes: 30)));
  final room = ControlRoom(clock, LocalControlRoomRepository());
  final c = await room.checkIn(assess(good), snapshot, technician: 'Max Schulz', descent: descent);
  return (room, c);
}

void main() {
  test('the bundled demo forecast loads and is labelled as bundled', () {
    final snapshots = parseBundledForecast(File('assets/demo_forecast.json').readAsStringSync(), {'ws_10m', 'wg_10m'});
    expect(snapshots, isNotEmpty);
    expect(snapshots.every((s) => s.bundled), isTrue);
    expect(snapshots.first.sourceLabel, startsWith('Bundled'));
  });

  test('a work slot needs work plus descent, and is the work time only', () {
    final a = assess(good);
    expect(a.decision, Decision.go);
    expect(a.workSlot!.start, eight);
    expect(a.workSlot!.end, eight.add(const Duration(hours: 3)));
  });

  group('check-in and control room', () {
    test('check-in moves the demo clock to the work start; be down by is the work end', () async {
      final (room, c) = await started();
      expect(room.now.difference(eight).inSeconds.abs(), lessThan(5));
      expect(c.mustBeDownBy, eight.add(const Duration(hours: 3)));
      expect(c.climbDownAt, eight.add(const Duration(hours: 2, minutes: 40)));
      expect(room.events.first.channel, AlertChannel.checkIn);
    });

    test('the climb-down alarm rings on the phone without data, then escalates, then overdue', () async {
      final (room, c) = await started();
      await room.setPhoneOnline(false);
      await room.advanceClock(const Duration(hours: 2, minutes: 41));
      expect(room.events.any((e) => e.channel == AlertChannel.local), isTrue);
      expect(c.alertRinging, isTrue);

      await room.advanceClock(replyTimeout);
      expect(room.events.any((e) => e.channel == AlertChannel.escalation), isTrue);

      await room.advanceClock(const Duration(minutes: 30));
      expect(room.events.first.channel, AlertChannel.overdue);
      expect(c.statusAt(room.now), TechnicianStatus.overdue);
    });

    test('confirming the alarm stops the escalation', () async {
      final (room, c) = await started();
      await room.advanceClock(const Duration(hours: 2, minutes: 41));
      await room.confirmAlert(c.id);
      await room.advanceClock(replyTimeout + const Duration(minutes: 1));
      expect(room.events.any((e) => e.channel == AlertChannel.escalation), isFalse);
    });

    test('a worse forecast goes by push when the phone has data', () async {
      final (room, c) = await started();
      final storm = addSyntheticStorm(good, eight.add(const Duration(minutes: 40)));
      final r = await room.applyForecastRun(rowsFor: (_) => storm, taskFor: (_) => repair);
      expect(r.worse, 1);
      expect(room.pushCount, greaterThan(0));
      expect(room.smsCount, 0);
      expect(c.mustBeDownBy.isBefore(eight.add(const Duration(hours: 3))), isTrue);
    });

    test('offline: a late update waits, and is delivered on reconnect without SMS', () async {
      final (room, c) = await started();
      await room.setPhoneOnline(false);
      final storm = addSyntheticStorm(good, eight.add(const Duration(hours: 2, minutes: 30)));
      await room.applyForecastRun(rowsFor: (_) => storm, taskFor: (_) => repair);
      expect(c.pendingUpdate, isNotNull);
      await room.setPhoneOnline(true);
      expect(room.smsCount, 0);
      expect(room.events.any((e) => e.text.startsWith('Delivered on reconnect')), isTrue);
    });

    test('offline with little time left: the update goes by SMS that fits one message', () async {
      final (room, c) = await started();
      await room.setPhoneOnline(false);
      await room.advanceClock(const Duration(hours: 2, minutes: 15));
      final storm = addSyntheticStorm(good, eight.add(const Duration(hours: 2, minutes: 30)));
      await room.applyForecastRun(rowsFor: (_) => storm, taskFor: (_) => repair);
      expect(room.smsCount, 1);
      expect(c.smsText!.length, lessThanOrEqualTo(180));
      await room.replySms(c.id);
      expect(c.smsRepliedAt, isNotNull);
    });

    test('a forecast that stays good sends nothing, and checked-out crews are not re-checked', () async {
      final (room, c) = await started();
      var r = await room.applyForecastRun(rowsFor: (_) => good, taskFor: (_) => repair);
      expect(r.worse, 0);
      await room.checkOut(c.id);
      r = await room.applyForecastRun(rowsFor: (_) => addSyntheticStorm(good, eight), taskFor: (_) => repair);
      expect(r.checked, 0);
      expect(room.smsCount, 0);
    });
  });
}
