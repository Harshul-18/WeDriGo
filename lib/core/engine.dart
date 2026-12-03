import 'format.dart';
import 'rules.dart';
import 'weather.dart';
import '../l10n/tr.dart';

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

/// Manager's nearby weather check: task start and end times at least this
/// long after the forecast download also need [managerWeatherBuffer] of
/// clear weather around them. Earlier times get only the normal check.
const Duration managerForecastLeadTime = Duration(hours: 6);
const Duration managerWeatherBuffer = Duration(hours: 4);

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

/// Checks every limit of [task] in one step. [alpha] below 1 tightens wind
/// limits for forecasts further ahead.
StepCheck checkStep(WeatherRow row, TaskRule task, {double alpha = 1}) {
  final breaches = <LimitBreach>[];
  for (final limit in task.limits) {
    final value = limit.valueIn(row.values);
    if (value == null || !limit.isSatisfied(value, alpha: alpha)) {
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

enum BufferStatus {
  /// No limit breaks in the checked buffer.
  clear,

  /// A limit breaks within the buffer: the slot is No-Go.
  breached,

  /// No limit breaks, but some steps have no forecast data.
  unverified,
}

/// Result of the nearby weather check for one slot.
class BufferCheck {
  final TimeSlot slot;
  final BufferStatus status;

  /// First step in the buffer where a limit breaks.
  final StepCheck? breach;

  /// First step in the buffer without forecast data.
  final DateTime? missingAt;

  /// False when the start was before the cutoff, so only the time after the
  /// end was checked.
  final bool checkedBefore;

  const BufferCheck(
    this.slot,
    this.status, {
    this.breach,
    this.missingAt,
    this.checkedBefore = true,
  });

  bool get breachBefore => breach != null && breach!.time.isBefore(slot.start);
}

/// Variables whose limits the nearby weather check ignores: they change
/// slowly or do not make the hours around a task unsafe. Temperature,
/// relative humidity, dew point, ice accumulation and visibility; surface
/// pressure, air density and radiation are not forecast variables yet.
const Set<String> bufferIgnoredVariables = {
  't_2m', // temperature
  'r_50m', 'rh_2m', // relative humidity
  'd_2m', // dew point
  'ia_bld1', // icing accumulation
  'vis', // visibility
  'heat_index', // heat index (calculated from temperature and humidity)
};

/// [task] with only the limits the nearby weather check uses.
TaskRule bufferRule(TaskRule task) => TaskRule(
      id: task.id,
      label: task.label,
      role: task.role,
      window: task.window,
      limits: [
        for (final l in task.limits)
          if (!bufferIgnoredVariables.contains(l.variable) &&
              !bufferIgnoredVariables.contains(l.sourceVariable))
            l,
      ],
      settings: task.settings,
    );

/// Download time plus [managerForecastLeadTime].
DateTime managerCutoff(DateTime downloadTime) => downloadTime.toUtc().add(managerForecastLeadTime);

/// Ranges [from, to) to check around [slot]: the [managerWeatherBuffer]
/// before the start when the start is at or after [cutoff], and after the
/// end when the end is at or after [cutoff]. Both outer edges (start − 4 h,
/// end + 4 h) are included.
List<(DateTime, DateTime)> bufferRanges(TimeSlot slot, DateTime cutoff) => [
      if (!slot.start.isBefore(cutoff)) (slot.start.subtract(managerWeatherBuffer), slot.start),
      if (!slot.end.isBefore(cutoff))
        (slot.end, slot.end.add(managerWeatherBuffer).add(forecastStep)),
    ];

/// Checks the weather within [managerWeatherBuffer] before and after [slot]
/// (the slot itself is the normal check's job). Only times from [cutoff]
/// onwards count: a slot that starts before it is checked after its end only,
/// and a slot that ends before it is not checked at all.
BufferCheck checkSlotBuffer({
  required Map<DateTime, WeatherRow> rowsByTime,
  required TaskRule task,
  required TimeSlot slot,
  required DateTime cutoff,
}) {
  final ranges = bufferRanges(slot, cutoff);
  DateTime? missingAt;
  for (final (from, to) in ranges) {
    for (var t = alignToStep(from); t.isBefore(to); t = t.add(forecastStep)) {
      final row = rowsByTime[t];
      if (row == null) {
        missingAt ??= t;
        continue;
      }
      final step = checkStep(row, task);
      final real = [for (final b in step.breaches) if (b.value != null) b];
      if (real.isNotEmpty) {
        return BufferCheck(slot, BufferStatus.breached,
            breach: StepCheck(t, real), checkedBefore: !slot.start.isBefore(cutoff));
      }
      if (!step.ok) missingAt ??= t;
    }
  }
  return BufferCheck(
    slot,
    missingAt == null ? BufferStatus.clear : BufferStatus.unverified,
    missingAt: missingAt,
    checkedBefore: !slot.start.isBefore(cutoff),
  );
}

/// First 10-minute step in [from, to) with no row, or null when all are there.
DateTime? firstMissingStep(Map<DateTime, WeatherRow> rowsByTime, DateTime from, DateTime to) {
  for (var t = alignToStep(from); t.isBefore(to); t = t.add(forecastStep)) {
    if (!rowsByTime.containsKey(t)) return t;
  }
  return null;
}

/// The manager's verdict for one working period with the nearby weather
/// check: a slot is only usable when every limit holds during it and within
/// [managerWeatherBuffer] before and after it (see [checkSlotBuffer]).
///
/// Go when such a slot starts at [workStart], Delay when one starts later
/// that day, otherwise No-Go. When the normal check's slot was ruled out,
/// [Assessment.buffer] says why.
Assessment assessManagerDay({
  required List<WeatherRow> rows,
  required TaskRule task,
  required Site site,
  required DateTime workStart,
  required DateTime workEnd,
  required Duration required,
  required DateTime cutoff,
  bool Function(TimeSlot slot)? nearbyWeatherAllows,
}) {
  final normal = checkTask(
    rows: rows,
    task: task,
    site: site,
    plannedStart: workStart,
    required: required,
    periodEnd: workEnd,
  );
  final first = normal.workSlot;
  if (first == null) return normal;

  final rule = task.organiserRule;
  final nearbyRule = bufferRule(rule);
  final byTime = {for (final r in rows) r.time: r};
  final ok = suitableStepTimes(rows, rule);

  BufferCheck? rejected;
  BufferCheck? chosen;
  var nearbyWeatherRejected = false;
  for (var start = first.start;
      !start.add(required).isAfter(workEnd);
      start = start.add(forecastStep)) {
    final slot = TimeSlot(start, start.add(required));
    var holds = true;
    for (var t = start; t.isBefore(slot.end); t = t.add(forecastStep)) {
      if (!ok.contains(t.millisecondsSinceEpoch)) {
        holds = false;
        break;
      }
    }
    if (!holds) continue;
    final check = checkSlotBuffer(rowsByTime: byTime, task: nearbyRule, slot: slot, cutoff: cutoff);
    if (check.status == BufferStatus.breached) {
      rejected ??= check;
      continue;
    }
    if (nearbyWeatherAllows != null && !nearbyWeatherAllows(slot)) {
      nearbyWeatherRejected = true;
      continue;
    }
    chosen = check;
    break;
  }

  if (chosen == null && nearbyWeatherRejected && rejected == null) {
    return Assessment(
      decision: Decision.noGo,
      task: normal.task,
      site: normal.site,
      plannedStart: normal.plannedStart,
      required: normal.required,
      periodEnd: normal.periodEnd,
      workSlot: null,
      suitableWindow: null,
      plannedBreach: normal.plannedBreach,
      windowEndBreach: normal.windowEndBreach,
      margins: const [],
      checks: normal.checks,
      nearbyWeatherBlocked: true,
    );
  }

  if (rejected == null && !nearbyWeatherRejected) {
    // The normal slot stands; note when the buffer could not be verified.
    return chosen?.status == BufferStatus.unverified ? normal.withBuffer(chosen!) : normal;
  }

  final slot = chosen?.slot;
  TimeSlot? window;
  StepCheck? windowEndBreach;
  if (slot != null) {
    for (final w in suitableWindows(normal.checks)) {
      if (!w.start.isAfter(slot.start) && !w.end.isBefore(slot.end)) {
        window = w;
        break;
      }
    }
    for (final c in normal.checks) {
      if (window != null && c.time == window.end) {
        if (!c.ok) windowEndBreach = c;
        break;
      }
    }
  }
  return Assessment(
    decision: slot == null
        ? Decision.noGo
        : (slot.start == normal.plannedStart ? Decision.go : Decision.delay),
    task: normal.task,
    site: normal.site,
    plannedStart: normal.plannedStart,
    required: normal.required,
    periodEnd: normal.periodEnd,
    workSlot: slot,
    suitableWindow: window,
    plannedBreach: normal.plannedBreach,
    windowEndBreach: windowEndBreach,
    margins: slot == null ? const [] : marginsOver(rows, rule, slot),
    checks: normal.checks,
    buffer: rejected,
    nearbyWeatherBlocked: nearbyWeatherRejected && chosen == null,
  );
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
  final Duration descent;

  /// The verdict from the organisers' thresholds alone, when WeDriGo's
  /// extra checks were applied. Null when they were not.
  final Decision? organiserDecision;

  /// What made the verdict stricter than [organiserDecision].
  final List<String> tightenedBy;

  /// Manager's nearby weather check: the slot ruled out by a limit breaking
  /// within 4 h of it, or the chosen slot when its buffer had missing data.
  /// Null when the check was off or found nothing to report.
  final BufferCheck? buffer;

  /// Nearby-area weather ruled out every otherwise suitable operation slot.
  final bool nearbyWeatherBlocked;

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
    this.organiserDecision,
    this.tightenedBy = const [],
    this.buffer,
    this.nearbyWeatherBlocked = false,
  });

  Assessment withBuffer(BufferCheck check) => Assessment(
        decision: decision,
        task: task,
        site: site,
        plannedStart: plannedStart,
        required: required,
        periodEnd: periodEnd,
        workSlot: workSlot,
        suitableWindow: suitableWindow,
        plannedBreach: plannedBreach,
        windowEndBreach: windowEndBreach,
        margins: margins,
        checks: checks,
        descent: descent,
        organiserDecision: organiserDecision,
        tightenedBy: tightenedBy,
        buffer: check,
        nearbyWeatherBlocked: nearbyWeatherBlocked,
      );

  /// Work plus descent: the continuous window the task needs.
  Duration get needed => required + descent;

  /// True when WeDriGo's checks gave a stricter verdict than the organisers'.
  bool get tightened =>
      organiserDecision != null && decision.stricterThan(organiserDecision!);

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

  /// Rope suspension needed against the task's cap, or null without a cap.
  ({Duration used, Duration cap})? get suspension {
    final cap = task.settings.maxSuspension;
    return cap == null ? null : (used: needed, cap: cap);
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
  bool Function(TimeSlot slot)? slotAllowed,
}) {
  final start = alignToStep(plannedStart);
  final checks = checkPeriod(rows, task, start, periodEnd);
  final need = required + descent;

  var decision = Decision.noGo;
  TimeSlot? workSlot;
  TimeSlot? window;
  var nearbyWeatherRejected = false;
  for (final w in suitableWindows(checks)) {
    var slotStart = w.start.isAfter(start) ? w.start : start;
    while (!slotStart.add(need).isAfter(w.end)) {
      final candidate = TimeSlot(slotStart, slotStart.add(required));
      if (slotAllowed != null && !slotAllowed(candidate)) {
        nearbyWeatherRejected = true;
        slotStart = slotStart.add(forecastStep);
        continue;
      }
      decision = slotStart == start ? Decision.go : Decision.delay;
      workSlot = candidate;
      window = w;
      break;
    }
    if (workSlot != null) break;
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
    nearbyWeatherBlocked: nearbyWeatherRejected && workSlot == null,
  );
}

/// WeDriGo's verdict: the organisers' rule plus checks that can only make
/// it stricter (gust at hook height, time to get down). The organisers'
/// verdict and the reason for any difference are kept on the result.
Assessment assessWithSafety({
  required List<WeatherRow> rows,
  required TaskRule task,
  required Site site,
  required DateTime plannedStart,
  required Duration required,
  required DateTime periodEnd,
  Duration descent = Duration.zero,
}) {
  Assessment run(TaskRule t, Duration d) => assessTask(
        rows: rows,
        task: t,
        site: site,
        plannedStart: plannedStart,
        required: required,
        periodEnd: periodEnd,
        descent: d,
      );
  final full = run(task, descent);
  final organiser = run(task.organiserRule, Duration.zero).decision;
  final reasons = <String>[];
  if (full.decision.stricterThan(organiser)) {
    if (task.hasExtraChecks && run(task, Duration.zero).decision.stricterThan(organiser)) {
      final gust = task.limits.firstWhere((l) => l.extra);
      reasons.add('${gust.label.toLowerCase()} ${gust.limitText}');
    }
    if (descent > Duration.zero &&
        run(task.organiserRule, descent).decision.stricterThan(organiser)) {
      reasons.add(trf('{0} to get down', [formatDuration(descent)]));
    }
    if (reasons.isEmpty) {
      // Only the two checks together tighten it: name both.
      if (task.hasExtraChecks) {
        final gust = task.limits.firstWhere((l) => l.extra);
        reasons.add('${gust.label.toLowerCase()} ${gust.limitText}');
      }
      if (descent > Duration.zero) reasons.add(trf('{0} to get down', [formatDuration(descent)]));
    }
  }
  return Assessment(
    decision: full.decision,
    task: full.task,
    site: full.site,
    plannedStart: full.plannedStart,
    required: full.required,
    periodEnd: full.periodEnd,
    workSlot: full.workSlot,
    suitableWindow: full.suitableWindow,
    plannedBreach: full.plannedBreach,
    windowEndBreach: full.windowEndBreach,
    margins: full.margins,
    checks: full.checks,
    descent: descent,
    organiserDecision: organiser,
    tightenedBy: reasons,
  );
}

/// Times (epoch ms) of the steps where every limit of [task] holds.
Set<int> suitableStepTimes(List<WeatherRow> rows, TaskRule task, {double alpha = 1}) => {
      for (final r in rows)
        if (checkStep(r, task, alpha: alpha).ok) r.time.millisecondsSinceEpoch,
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
  /// Who does it: a person's name today; a group would work the same way.
  final String assignee;

  const PlanJob(this.task, this.assignee);
}

class PlannedJob {
  final PlanJob job;
  final Duration required;

  /// Assigned slot, or null when the job does not fit.
  final TimeSlot? slot;

  /// Earliest slot the weather allows, ignoring the assignee's other jobs.
  final TimeSlot? weatherSlot;

  const PlannedJob(this.job, this.required, this.slot, this.weatherSlot);
}

/// Places each job in the earliest suitable slot inside working hours.
///
/// Longer jobs are placed first, and one assignee never gets two overlapping
/// jobs. Whole-working-period tasks (site access) check the period only and
/// do not occupy the assignee.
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
    final who = job.assignee.trim().toLowerCase();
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
      busy: busy[who] ?? const [],
    );
    if (slot != null && !job.task.coversWorkingPeriod) {
      (busy[who] ??= []).add(slot);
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

  /// Margin applied to wind limits for this day (1 = none).
  final double alpha;

  /// True when the day passes the limits but not with the lead-time margin:
  /// a Tentative Go, to re-check at the next forecast run.
  final bool tentative;

  const DayOutlook(
    this.day,
    this.plannedStart,
    this.earliest, {
    this.outside = false,
    this.alpha = 1,
    this.tentative = false,
  });

  bool get plannedTimeSuitable => earliest != null && earliest!.start == plannedStart;
}

/// Lead-time margin for the manager's 7-day view, inspired by the DNV
/// alpha factor: day 1 none, days 2–3 wind limits × 0.9, days 4–7 × 0.8.
/// Illustrative values, set per site in a deployment.
double managerAlpha(int dayIndex) => dayIndex == 0 ? 1 : (dayIndex <= 2 ? 0.9 : 0.8);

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
  double Function(int dayIndex)? alphaForDay,
}) {
  final ok = suitableStepTimes(rows, task);
  final strictByAlpha = <double, Set<int>>{};
  final outlook = <DayOutlook>[];
  for (var d = 0; d < days; d++) {
    final day = firstDay.add(Duration(days: d));
    final start = alignToStep(day.add(startOffset));
    final end = day.add(endOffset);
    final earliest = earliestSlot(okTimes: ok, from: start, to: end, required: required);
    final alpha = alphaForDay?.call(d) ?? 1;
    var tentative = false;
    if (alpha < 1 && earliest != null) {
      final strictOk =
          strictByAlpha.putIfAbsent(alpha, () => suitableStepTimes(rows, task, alpha: alpha));
      final strict = earliestSlot(okTimes: strictOk, from: start, to: end, required: required);
      tentative = strict == null || strict.start != earliest.start;
    }
    outlook.add(DayOutlook(day, start, earliest, alpha: alpha, tentative: tentative));
  }
  return outlook;
}

// ---------------------------------------------------------------------------
// The decision the app uses.
//
// Only the organisers' limits from assets/thresholds.csv decide Go, Delay or
// No-Go. WeDriGo's stricter checks above (time to get down added to the
// window, gust at hook height) are kept in the code but not used here. The
// time to get down only sets the climb-down alarm.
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
  bool Function(TimeSlot slot)? slotAllowed,
}) =>
    assessTask(
      rows: rows,
      task: task.organiserRule,
      site: site,
      plannedStart: plannedStart,
      required: required,
      periodEnd: periodEnd,
      slotAllowed: slotAllowed,
    );

// ---------------------------------------------------------------------------
// Yellow warning.
//
// A limit that breaks shortly before or after the planned work, far enough
// ahead that the forecast may still move. It never changes Go, Delay or
// No-Go. The 4 h margin and 6 h lead time come from a study of weather
// fronts in Australia: a first estimate, not a standard.
// ---------------------------------------------------------------------------

/// How far before the planned start and after the planned end is watched.
const Duration yellowWarningMargin = Duration(hours: 4);

/// Only forecast steps at least this long after the check count.
const Duration yellowWarningLeadTime = Duration(hours: 6);

/// The first step from [yellowWarningMargin] before [plannedStart] to
/// [yellowWarningMargin] after the planned end where a limit of [task] is
/// exceeded, counting only steps at least [yellowWarningLeadTime] after
/// [now]. Uses the organisers' limits, like [checkTask]. A missing value is
/// not counted as exceeded. Null when no step qualifies.
StepCheck? yellowWarningStep({
  required List<WeatherRow> rows,
  required TaskRule task,
  required DateTime plannedStart,
  required Duration required,
  required DateTime now,
}) {
  final from = plannedStart.subtract(yellowWarningMargin);
  final to = plannedStart.add(required).add(yellowWarningMargin);
  final earliest = now.toUtc().add(yellowWarningLeadTime);
  final limits = task.organiserRule.limits;
  for (final row in rows) {
    if (row.time.isBefore(earliest) || row.time.isBefore(from) || row.time.isAfter(to)) continue;
    final breaches = <LimitBreach>[];
    for (final limit in limits) {
      final value = limit.valueIn(row.values);
      if (value != null && !limit.isSatisfied(value)) breaches.add(LimitBreach(limit, value));
    }
    if (breaches.isNotEmpty) return StepCheck(row.time, breaches);
  }
  return null;
}

/// The first step within [yellowWarningMargin] after [slot] ends where an
/// organiser limit of [task] breaks, or null. For the manager's week: a Go
/// that ends just before a storm still counts as Go, but the screen says so.
/// Information only; it never changes the verdict.
StepCheck? weatherTurnAfter({
  required List<WeatherRow> rows,
  required TaskRule task,
  required TimeSlot slot,
}) {
  final to = slot.end.add(yellowWarningMargin);
  final limits = task.organiserRule.limits;
  for (final row in rows) {
    if (row.time.isBefore(slot.end) || row.time.isAfter(to)) continue;
    final breaches = <LimitBreach>[];
    for (final limit in limits) {
      final value = limit.valueIn(row.values);
      if (value != null && !limit.isSatisfied(value)) breaches.add(LimitBreach(limit, value));
    }
    if (breaches.isNotEmpty) return StepCheck(row.time, breaches);
  }
  return null;
}

/// The earliest slot of [required] in [from, to] where every organiser limit
/// of [task] holds, starting at least [yellowWarningLeadTime] after [now].
TimeSlot? rescheduleSlot({
  required List<WeatherRow> rows,
  required TaskRule task,
  required DateTime from,
  required DateTime to,
  required Duration required,
  required DateTime now,
}) {
  final notBefore = now.toUtc().add(yellowWarningLeadTime);
  return earliestSlot(
    okTimes: suitableStepTimes(rows, task.organiserRule),
    from: from.isAfter(notBefore) ? from : notBefore,
    to: to,
    required: required,
  );
}

extension AssessmentTimes on Assessment {
  /// The end of the work slot: the technician must be on the ground by then.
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
