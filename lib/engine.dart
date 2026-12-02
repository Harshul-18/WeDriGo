import 'rules.dart';
import 'weather.dart';

enum Decision {
  go('Go'),
  delay('Delay'),
  noGo('No-Go');

  final String label;
  const Decision(this.label);

  static Decision fromLabel(String value) => Decision.values.firstWhere(
        (d) => d.label == value,
        orElse: () => Decision.noGo,
      );
}

class RowCheck {
  final DateTime time;
  final bool ok;
  final String? failingRule;

  const RowCheck({
    required this.time,
    required this.ok,
    this.failingRule,
  });
}

class SafeWindow {
  final DateTime start;
  final DateTime end;

  const SafeWindow({required this.start, required this.end});

  Duration get duration => end.difference(start);

  String formatUtc() => '${_hhmm(start)}–${_hhmm(end)} UTC';
}

class SafetyResult {
  final Decision decision;
  final SafeWindow? bestWindow;
  final String reason;
  final DateTime plannedStart;
  final String siteLabel;
  final String taskLabel;
  final DateTime checkedAt;
  final String? yellowWarning;
  final DateTime? suggestedRescheduleStart;
  final String? rescheduleSearchError;

  const SafetyResult({
    required this.decision,
    required this.bestWindow,
    required this.reason,
    required this.plannedStart,
    required this.siteLabel,
    required this.taskLabel,
    required this.checkedAt,
    this.yellowWarning,
    this.suggestedRescheduleStart,
    this.rescheduleSearchError,
  });

  Map<String, dynamic> toJson() => {
        'decision': decision.label,
        'bestWindowStart': bestWindow?.start.toIso8601String(),
        'bestWindowEnd': bestWindow?.end.toIso8601String(),
        'reason': reason,
        'plannedStart': plannedStart.toIso8601String(),
        'siteLabel': siteLabel,
        'taskLabel': taskLabel,
        'checkedAt': checkedAt.toIso8601String(),
        'yellowWarning': yellowWarning,
        'suggestedRescheduleStart':
            suggestedRescheduleStart?.toIso8601String(),
        'rescheduleSearchError': rescheduleSearchError,
      };

  factory SafetyResult.fromJson(Map<String, dynamic> json) {
    final startStr = json['bestWindowStart'] as String?;
    final endStr = json['bestWindowEnd'] as String?;
    final suggestedStartStr = json['suggestedRescheduleStart'] as String?;
    return SafetyResult(
      decision: Decision.fromLabel(json['decision'] as String? ?? 'No-Go'),
      bestWindow: (startStr != null && endStr != null)
          ? SafeWindow(
              start: DateTime.parse(startStr).toUtc(),
              end: DateTime.parse(endStr).toUtc(),
            )
          : null,
      reason: json['reason'] as String? ?? '',
      plannedStart: DateTime.parse(json['plannedStart'] as String).toUtc(),
      siteLabel: json['siteLabel'] as String? ?? '',
      taskLabel: json['taskLabel'] as String? ?? '',
      checkedAt: DateTime.parse(json['checkedAt'] as String).toUtc(),
      yellowWarning: json['yellowWarning'] as String?,
      suggestedRescheduleStart: suggestedStartStr == null
          ? null
          : DateTime.parse(suggestedStartStr).toUtc(),
      rescheduleSearchError: json['rescheduleSearchError'] as String?,
    );
  }

  SafetyResult withRescheduleOutcome({
    DateTime? suggestedStart,
    String? searchError,
  }) =>
      SafetyResult(
        decision: decision,
        bestWindow: bestWindow,
        reason: reason,
        plannedStart: plannedStart,
        siteLabel: siteLabel,
        taskLabel: taskLabel,
        checkedAt: checkedAt,
        yellowWarning: yellowWarning,
        suggestedRescheduleStart: suggestedStart,
        rescheduleSearchError: searchError,
      );
}

/// Evaluates a single 10-minute [WeatherRow] against [task].
RowCheck checkRow(WeatherRow row, TaskRule task) {
  for (final limit in task.limits) {
    final value = row.values[limit.variable];
    if (value == null) {
      return RowCheck(
        time: row.time,
        ok: false,
        failingRule: '${limit.variable} missing',
      );
    }
    if (!limit.isSatisfied(value)) {
      return RowCheck(
        time: row.time,
        ok: false,
        failingRule: limit.describeFailure(value),
      );
    }
  }
  return RowCheck(time: row.time, ok: true);
}

/// Finds all consecutive OK windows of at least [requiredHours].
List<SafeWindow> findSafeWindows(List<RowCheck> checks, int requiredHours) {
  const step = Duration(minutes: 10);
  final minDuration = Duration(hours: requiredHours);
  final windows = <SafeWindow>[];

  DateTime? runStart;
  DateTime? prevTime;

  void flushRun() {
    if (runStart != null && prevTime != null) {
      final end = prevTime!.add(step);
      if (end.difference(runStart!) >= minDuration) {
        windows.add(SafeWindow(start: runStart!, end: end));
      }
    }
    runStart = null;
    prevTime = null;
  }

  for (final check in checks) {
    if (!check.ok) {
      flushRun();
      continue;
    }
    if (runStart == null) {
      runStart = check.time;
      prevTime = check.time;
    } else if (check.time.difference(prevTime!) == step) {
      prevTime = check.time;
    } else {
      flushRun();
      runStart = check.time;
      prevTime = check.time;
    }
  }
  flushRun();

  return windows;
}

/// Returns the earliest safe task start at or after [notBeforeUtc].
DateTime? findRescheduleStart({
  required List<WeatherRow> rows,
  required TaskRule task,
  required DateTime notBeforeUtc,
}) {
  final windows = findSafeWindows(
    [for (final row in rows) checkRow(row, task)],
    task.requiredHours,
  );
  final earliestStart = _ceilToForecastStep(notBeforeUtc.toUtc());

  for (final window in windows) {
    final candidate = window.start.isAfter(earliestStart)
        ? window.start
        : earliestStart;
    if (!candidate.add(Duration(hours: task.requiredHours)).isAfter(window.end)) {
      return candidate;
    }
  }
  return null;
}

/// Evaluates [rows] for [task] starting at [plannedStartUtc].
SafetyResult evaluateSafety({
  required List<WeatherRow> rows,
  required TaskRule task,
  required Site site,
  required DateTime plannedStartUtc,
  DateTime? nowUtc,
}) {
  final now = nowUtc?.toUtc() ?? DateTime.now().toUtc();
  if (rows.isEmpty) {
    return SafetyResult(
      decision: Decision.noGo,
      bestWindow: null,
      reason: 'No weather data available for this date.',
      plannedStart: plannedStartUtc,
      siteLabel: site.label,
      taskLabel: task.label,
      checkedAt: now,
    );
  }

  final checks = [for (final r in rows) checkRow(r, task)];
  final warningWindowStart = plannedStartUtc.subtract(const Duration(hours: 4));
  final warningWindowEnd = plannedStartUtc
      .add(Duration(hours: task.requiredHours + 4));
  final minimumLeadTime = now.add(const Duration(hours: 6));
  String? yellowWarning;
  for (final row in rows) {
    if (row.time.isBefore(minimumLeadTime) ||
        row.time.isBefore(warningWindowStart) ||
        row.time.isAfter(warningWindowEnd)) {
      continue;
    }
    for (final limit in task.limits) {
      final value = row.values[limit.variable];
      if (value != null && !limit.isSatisfied(value)) {
        yellowWarning =
            'Threshold exceeded at ${_formatUtc(row.time)}: '
            '${limit.describeFailure(value)}. '
            'Forecast lead time is at least 6 hours.';
        break;
      }
    }
    if (yellowWarning != null) break;
  }
  final windows = findSafeWindows(checks, task.requiredHours);
  final plannedEnd = plannedStartUtc.add(Duration(hours: task.requiredHours));

  // 1. Go: planned time fits inside a safe window.
  for (final w in windows) {
    if (!plannedStartUtc.isBefore(w.start) && !plannedEnd.isAfter(w.end)) {
      return SafetyResult(
        decision: Decision.go,
        bestWindow: w,
        reason:
            'Planned ${task.requiredHours}h fits inside safe window ${w.formatUtc()}.',
        plannedStart: plannedStartUtc,
        siteLabel: site.label,
        taskLabel: task.label,
        checkedAt: now,
        yellowWarning: yellowWarning,
      );
    }
  }

  // Pick a representative failure near plannedStart (or first failure).
  final plannedFailure = checks.firstWhere(
    (c) => !c.ok && !c.time.isBefore(plannedStartUtc) && c.time.isBefore(plannedEnd),
    orElse: () => checks.firstWhere(
      (c) => !c.ok,
      orElse: () => RowCheck(
        time: plannedStartUtc,
        ok: false,
        failingRule: 'insufficient consecutive hours',
      ),
    ),
  );
  final failText = plannedFailure.failingRule ?? 'limits exceeded';

  // 2. Delay: another safe window exists on this day.
  if (windows.isNotEmpty) {
    final best = windows.firstWhere(
      (w) => !w.start.isBefore(plannedStartUtc),
      orElse: () => windows.first,
    );
    return SafetyResult(
      decision: Decision.delay,
      bestWindow: best,
      reason: 'Unsafe at planned time ($failText). Safe window: ${best.formatUtc()}.',
      plannedStart: plannedStartUtc,
      siteLabel: site.label,
      taskLabel: task.label,
      checkedAt: now,
      yellowWarning: yellowWarning,
    );
  }

  // 3. No-Go: no safe window >= requiredHours exists.
  return SafetyResult(
    decision: Decision.noGo,
    bestWindow: null,
    reason: 'No ${task.requiredHours}h safe window found ($failText).',
    plannedStart: plannedStartUtc,
    siteLabel: site.label,
    taskLabel: task.label,
    checkedAt: now,
    yellowWarning: yellowWarning,
  );
}

DateTime _ceilToForecastStep(DateTime time) {
  final stepMilliseconds = const Duration(minutes: 10).inMilliseconds;
  final timestamp = time.millisecondsSinceEpoch;
  final rounded =
      ((timestamp + stepMilliseconds - 1) ~/ stepMilliseconds) *
          stepMilliseconds;
  return DateTime.fromMillisecondsSinceEpoch(rounded, isUtc: true);
}

String _formatUtc(DateTime time) {
  final utc = time.toUtc();
  final date =
      '${utc.year}-${utc.month.toString().padLeft(2, '0')}-${utc.day.toString().padLeft(2, '0')}';
  final clock =
      '${utc.hour.toString().padLeft(2, '0')}:${utc.minute.toString().padLeft(2, '0')}';
  return '$date $clock UTC';
}

String _hhmm(DateTime t) {
  final u = t.toUtc();
  final h = u.hour.toString().padLeft(2, '0');
  final m = u.minute.toString().padLeft(2, '0');
  return '$h:$m';
}
