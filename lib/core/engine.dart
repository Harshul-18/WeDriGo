import 'rules.dart';
import 'weather.dart';

enum Decision {
  go('Go'),
  delay('Delay'),
  noGo('No-Go');

  final String label;
  const Decision(this.label);

  /// True when this decision is stricter than [other] (Go < Delay < No-Go).
  bool stricterThan(Decision other) => index > other.index;
}

const Duration forecastStep = Duration(minutes: 10);

/// Rounds [time] up to the next 10-minute forecast step.
DateTime alignToStep(DateTime time) {
  final ms = time.toUtc().millisecondsSinceEpoch;
  final step = forecastStep.inMilliseconds;
  final rest = ms % step;
  return DateTime.fromMillisecondsSinceEpoch(
    rest == 0 ? ms : ms - rest + step,
    isUtc: true,
  );
}

class LimitBreach {
  final LimitRule rule;

  /// Null when the forecast has no value for the variable.
  final double? value;

  const LimitBreach(this.rule, this.value);
}

class StepCheck {
  final DateTime time;
  final List<LimitBreach> breaches;

  const StepCheck(this.time, this.breaches);

  bool get ok => breaches.isEmpty;
}

/// Checks every limit of [task] in one step.
StepCheck checkStep(WeatherRow row, TaskRule task) {
  final breaches = <LimitBreach>[];
  for (final limit in task.limits) {
    final value = limit.valueIn(row.values);
    if (value == null || !limit.isSatisfied(value)) {
      breaches.add(LimitBreach(limit, value));
    }
  }
  return StepCheck(row.time, breaches);
}

class TimeSlot {
  final DateTime start;
  final DateTime end;

  const TimeSlot(this.start, this.end);

  Duration get duration => end.difference(start);

  bool overlaps(TimeSlot other) =>
      start.isBefore(other.end) && other.start.isBefore(end);
}

List<StepCheck> checkPeriod(
  List<WeatherRow> rows,
  TaskRule task,
  DateTime from,
  DateTime to,
) =>
    [
      for (final r in rows)
        if (!r.time.isBefore(from) && r.time.isBefore(to)) checkStep(r, task),
    ];

/// Longest runs of consecutive suitable steps. A missing step ends a run.
List<TimeSlot> suitableWindows(List<StepCheck> checks) {
  final windows = <TimeSlot>[];
  DateTime? start;
  DateTime? last;
  for (final c in checks) {
    if (c.ok && start != null && c.time.difference(last!) == forecastStep) {
      last = c.time;
      continue;
    }
    if (start != null) windows.add(TimeSlot(start, last!.add(forecastStep)));
    start = c.ok ? c.time : null;
    last = start;
  }
  if (start != null) windows.add(TimeSlot(start, last!.add(forecastStep)));
  return windows;
}

/// The value closest to a limit inside a work slot.
class LimitMargin {
  final LimitRule rule;
  final double worstValue;
  final DateTime worstTime;

  const LimitMargin(this.rule, this.worstValue, this.worstTime);

  double get margin => rule.margin(worstValue);

  bool get isTight => margin < rule.tightBand;
}

List<LimitMargin> marginsOver(List<WeatherRow> rows, TaskRule task, TimeSlot slot) {
  final inSlot = [
    for (final r in rows)
      if (!r.time.isBefore(slot.start) && r.time.isBefore(slot.end)) r,
  ];
  final margins = <LimitMargin>[];
  for (final rule in task.limits) {
    LimitMargin? worst;
    for (final row in inSlot) {
      final value = rule.valueIn(row.values);
      if (value == null) continue;
      if (worst == null || rule.margin(value) < worst.margin) {
        worst = LimitMargin(rule, value, row.time);
      }
    }
    if (worst != null) margins.add(worst);
  }
  return margins;
}

class Assessment {
  final Decision decision;
  final TaskRule task;
  final Site site;

  /// Planned start, rounded up to a forecast step.
  final DateTime plannedStart;
  final Duration required;
  final DateTime periodEnd;

  /// The planned slot for Go, the first later slot for Delay.
  final TimeSlot? workSlot;

  /// The continuous suitable window that contains [workSlot].
  final TimeSlot? suitableWindow;

  /// First failing step inside the planned slot.
  final StepCheck? plannedBreach;

  /// The step where [suitableWindow] ends, if a limit breaks there.
  final StepCheck? windowEndBreach;

  final List<LimitMargin> margins;
  final List<StepCheck> checks;

  /// Time to get down after the work, included in the window the task needs.
  /// Always zero in the decision the app uses ([checkTask]).
  final Duration descent;

  const Assessment({
    required this.decision,
    required this.task,
    required this.site,
    required this.plannedStart,
    required this.required,
    required this.periodEnd,
    required this.workSlot,
    required this.suitableWindow,
    required this.plannedBreach,
    required this.windowEndBreach,
    required this.margins,
    required this.checks,
    this.descent = Duration.zero,
  });

  /// Work plus descent: the continuous window the task needs.
  Duration get needed => required + descent;

  /// Time to be back on the ground: when conditions break, or the end of
  /// work plus descent when they hold.
  DateTime? get mustBeDownBy {
    final slot = workSlot;
    if (slot == null) return null;
    final window = suitableWindow;
    if (window != null && windowEndBreach != null) return window.end;
    return slot.end.add(descent);
  }

  /// Latest start that still leaves time for the work and the descent
  /// before conditions break. Null when conditions hold to the period end.
  DateTime? get latestSafeStart {
    final window = suitableWindow;
    if (window == null || windowEndBreach == null) return null;
    return window.end.subtract(needed);
  }

  List<LimitMargin> get tightMargins => [for (final m in margins) if (m.isTight) m];

  /// A Go or Delay whose slot comes close to a limit.
  bool get caution => decision != Decision.noGo && tightMargins.isNotEmpty;

  /// Latest time to start climbing down before conditions break.
  ///
  /// Advice only; it does not change [decision].
  DateTime? climbDownBy(Duration climbDown) {
    final window = suitableWindow;
    if (window == null || windowEndBreach == null) return null;
    return window.end.subtract(climbDown);
  }

  /// How long each limit is broken in the assessed period, longest first.
  List<MapEntry<LimitRule, Duration>> get breachTime {
    final counts = <LimitRule, int>{};
    for (final c in checks) {
      for (final b in c.breaches) {
        counts[b.rule] = (counts[b.rule] ?? 0) + 1;
      }
    }
    return [
      for (final e in counts.entries) MapEntry(e.key, forecastStep * e.value),
    ]..sort((a, b) => b.value.compareTo(a.value));
  }
}

/// Go when every limit holds for [required] from [plannedStart]; Delay when a
/// later continuous window fits before [periodEnd]; otherwise No-Go.
///
/// [descent] is added to the window: the task needs work plus the time to
/// get down. With zero descent this is exactly the organisers' rule.
Assessment assessTask({
  required List<WeatherRow> rows,
  required TaskRule task,
  required Site site,
  required DateTime plannedStart,
  required Duration required,
  required DateTime periodEnd,
  Duration descent = Duration.zero,
}) {
  final start = alignToStep(plannedStart);
  final checks = checkPeriod(rows, task, start, periodEnd);
  final need = required + descent;

  var decision = Decision.noGo;
  TimeSlot? workSlot;
  TimeSlot? window;
  for (final w in suitableWindows(checks)) {
    final slotStart = w.start.isAfter(start) ? w.start : start;
    if (w.end.difference(slotStart) < need) continue;
    decision = slotStart == start ? Decision.go : Decision.delay;
    workSlot = TimeSlot(slotStart, slotStart.add(required));
    window = w;
    break;
  }

  final plannedEnd = start.add(need);
  StepCheck? plannedBreach;
  for (final c in checks) {
    if (!c.time.isBefore(plannedEnd)) break;
    if (!c.ok) {
      plannedBreach = c;
      break;
    }
  }

  StepCheck? windowEndBreach;
  if (window != null) {
    for (final c in checks) {
      if (c.time == window.end) {
        if (!c.ok) windowEndBreach = c;
        break;
      }
    }
  }

  return Assessment(
    decision: decision,
    task: task,
    site: site,
    plannedStart: start,
    required: required,
    periodEnd: periodEnd,
    workSlot: workSlot,
    suitableWindow: window,
    plannedBreach: plannedBreach,
    windowEndBreach: windowEndBreach,
    margins: workSlot == null ? const [] : marginsOver(rows, task, workSlot),
    checks: checks,
    descent: descent,
  );
}

/// Times (epoch ms) of the steps where every limit of [task] holds.
Set<int> suitableStepTimes(List<WeatherRow> rows, TaskRule task) => {
      for (final r in rows)
        if (checkStep(r, task).ok) r.time.millisecondsSinceEpoch,
    };

/// Earliest continuous slot of [required] in [from, to] that avoids [busy].
TimeSlot? earliestSlot({
  required Set<int> okTimes,
  required DateTime from,
  required DateTime to,
  required Duration required,
  List<TimeSlot> busy = const [],
}) {
  if (required <= Duration.zero) return null;
  for (var start = alignToStep(from);
      !start.add(required).isAfter(to);
      start = start.add(forecastStep)) {
    final slot = TimeSlot(start, start.add(required));
    if (busy.any(slot.overlaps)) continue;
    var ok = true;
    for (var t = start; t.isBefore(slot.end); t = t.add(forecastStep)) {
      if (!okTimes.contains(t.millisecondsSinceEpoch)) {
        ok = false;
        break;
      }
    }
    if (ok) return slot;
  }
  return null;
}

class PlanJob {
  final TaskRule task;
  final String crew;

  const PlanJob(this.task, this.crew);
}

class PlannedJob {
  final PlanJob job;
  final Duration required;

  /// Assigned slot, or null when the job does not fit.
  final TimeSlot? slot;

  /// Earliest slot the weather allows, ignoring the crew's other jobs.
  final TimeSlot? weatherSlot;

  const PlannedJob(this.job, this.required, this.slot, this.weatherSlot);
}

/// Places each job in the earliest suitable slot inside working hours.
///
/// Longer jobs are placed first, and one crew never gets two overlapping
/// jobs. Whole-working-period tasks (site access) check the period only and
/// do not occupy the crew.
List<PlannedJob> planDay({
  required List<WeatherRow> rows,
  required List<PlanJob> jobs,
  required DateTime workStart,
  required DateTime workEnd,
}) {
  final workPeriod = workEnd.difference(workStart);
  Duration requiredFor(PlanJob job) => job.task.window ?? workPeriod;

  final okByTask = <String, Set<int>>{};
  final order = List.generate(jobs.length, (i) => i)
    ..sort((a, b) {
      final byLength = requiredFor(jobs[b]).compareTo(requiredFor(jobs[a]));
      return byLength != 0 ? byLength : a.compareTo(b);
    });

  final busy = <String, List<TimeSlot>>{};
  final slots = List<TimeSlot?>.filled(jobs.length, null);
  final weatherSlots = List<TimeSlot?>.filled(jobs.length, null);
  for (final i in order) {
    final job = jobs[i];
    final ok = okByTask.putIfAbsent(job.task.id, () => suitableStepTimes(rows, job.task));
    final crew = job.crew.trim().toLowerCase();
    weatherSlots[i] = earliestSlot(
      okTimes: ok,
      from: workStart,
      to: workEnd,
      required: requiredFor(job),
    );
    final slot = earliestSlot(
      okTimes: ok,
      from: workStart,
      to: workEnd,
      required: requiredFor(job),
      busy: busy[crew] ?? const [],
    );
    if (slot != null && !job.task.coversWorkingPeriod) {
      (busy[crew] ??= []).add(slot);
    }
    slots[i] = slot;
  }

  return [
    for (var i = 0; i < jobs.length; i++)
      PlannedJob(jobs[i], requiredFor(jobs[i]), slots[i], weatherSlots[i]),
  ];
}

class DayOutlook {
  final DateTime day;
  final DateTime plannedStart;
  final TimeSlot? earliest;

  /// True for a day outside the assessed days, so nothing is known about it.
  final bool outside;

  const DayOutlook(this.day, this.plannedStart, this.earliest, {this.outside = false});

  bool get plannedTimeSuitable => earliest != null && earliest!.start == plannedStart;
}

/// For each day, the earliest slot of [required] between the two offsets
/// from midnight UTC.
List<DayOutlook> dayOutlook({
  required List<WeatherRow> rows,
  required TaskRule task,
  required DateTime firstDay,
  required int days,
  required Duration startOffset,
  required Duration endOffset,
  required Duration required,
}) {
  final ok = suitableStepTimes(rows, task);
  final outlook = <DayOutlook>[];
  for (var d = 0; d < days; d++) {
    final day = firstDay.add(Duration(days: d));
    final start = alignToStep(day.add(startOffset));
    final end = day.add(endOffset);
    final earliest = earliestSlot(okTimes: ok, from: start, to: end, required: required);
    outlook.add(DayOutlook(day, start, earliest));
  }
  return outlook;
}

// ---------------------------------------------------------------------------
// The decision the app uses.
//
// Only the organisers' limits from assets/thresholds.csv decide Go, Delay or
// No-Go. The time to get down only sets the climb-down alarm.
// ---------------------------------------------------------------------------

/// Go, Delay or No-Go under the organisers' rule:
/// - Go: every limit holds for [required] from [plannedStart].
/// - Delay: the planned slot fails, but a continuous window of [required]
///   starts later, before [periodEnd].
/// - No-Go: no such window before [periodEnd].
Assessment checkTask({
  required List<WeatherRow> rows,
  required TaskRule task,
  required Site site,
  required DateTime plannedStart,
  required Duration required,
  required DateTime periodEnd,
}) =>
    assessTask(
      rows: rows,
      task: task,
      site: site,
      plannedStart: plannedStart,
      required: required,
      periodEnd: periodEnd,
    );

extension AssessmentTimes on Assessment {
  /// The end of the work slot: the crew must be on the ground by then.
  DateTime? get beDownBy => workSlot?.end;

  /// The longest run of suitable weather in the assessed period.
  Duration get longestSafeStretch {
    var longest = Duration.zero;
    for (final w in suitableWindows(checks)) {
      if (w.duration > longest) longest = w.duration;
    }
    return longest;
  }
}

/// Forecast-drift warning for a Go (an idea from Jannis).
///
/// Forecasts further ahead can shift by hours, so a limit that breaks
/// shortly before or after the work could move onto it. This finds the
/// broken step closest to [work], looking [site.warnAround] either side and
/// only at forecast points at least [site.warnAfter] after [now] (nearer
/// forecasts are trusted). Information only: it never changes the decision.
StepCheck? nearbyBreach({
  required List<WeatherRow> rows,
  required TaskRule task,
  required Site site,
  required TimeSlot work,
  required DateTime now,
}) {
  final from = work.start.subtract(site.warnAround);
  final to = work.end.add(site.warnAround);
  final trustedUntil = now.add(site.warnAfter);
  StepCheck? closest;
  Duration? closestGap;
  for (final row in rows) {
    final t = row.time;
    if (t.isBefore(from) || t.isAfter(to) || t.isBefore(trustedUntil)) continue;
    if (!t.isBefore(work.start) && t.isBefore(work.end)) continue; // inside the work: already checked
    final step = checkStep(row, task);
    if (step.ok) continue;
    final gap = t.isBefore(work.start) ? work.start.difference(t) : t.difference(work.end);
    if (closestGap == null || gap < closestGap) {
      closest = step;
      closestGap = gap;
    }
  }
  return closest;
}
