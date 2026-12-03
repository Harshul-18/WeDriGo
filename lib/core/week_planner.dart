// The manager's week planner. Deterministic: no AI.
//
// Each job needs one continuous window of its task length on one day, inside
// working hours (08:00–17:00 UTC), where all the organisers' limits hold
// (no extra margins). Jobs are placed by priority, then longer jobs first,
// then the earliest deadline, each on the earliest day and slot where the
// weather fits and a technician with the skill is free.

import 'config.dart';
import 'technicians.dart';
import 'engine.dart';
import 'format.dart';
import 'rules.dart';
import 'weather.dart';

/// One job to schedule.
class WeekJob {
  final String id;
  final TaskRule task;
  final Site site;

  /// Optional first and last day (date-only, UTC) the job may be done.
  final DateTime? earliest;
  final DateTime? deadline;

  /// Where the job came from, e.g. "From Sara Klein's damage report: Blade: crack".
  final String? note;

  const WeekJob({required this.id, required this.task, required this.site, this.earliest, this.deadline, this.note});

  Duration get length => task.window ?? const Duration(minutes: workEndMinutes - workStartMinutes);
}

/// A job with its technician and slot.
class PlacedJob {
  final WeekJob job;
  final String technician;
  final TimeSlot slot;

  const PlacedJob(this.job, this.technician, this.slot);

  DateTime get day => siteDay(slot.start);
}

/// A job that did not fit, with the reason.
class UnplacedJob {
  final WeekJob job;
  final String reason;

  const UnplacedJob(this.job, this.reason);
}

class WeekPlan {
  final DateTime fromDay;
  final int days;
  final List<PlacedJob> placed;
  final List<UnplacedJob> unplaced;

  /// Site access per site id and day: Go, No-Go, or null without data.
  final Map<String, Map<DateTime, Decision?>> access;

  const WeekPlan({
    required this.fromDay,
    required this.days,
    required this.placed,
    required this.unplaced,
    required this.access,
  });

  List<DateTime> get dayList => [for (var i = 0; i < days; i++) fromDay.add(Duration(days: i))];

  /// Hours planned per technician this week.
  Map<String, Duration> get technicianHours {
    final hours = <String, Duration>{};
    for (final p in placed) {
      hours[p.technician] = (hours[p.technician] ?? Duration.zero) + p.slot.duration;
    }
    return hours;
  }
}

/// Plans [jobs] for [days] days from [fromDay]. [rowsBySite] holds each
/// site's forecast; a site without rows gets "No forecast" for its jobs.
/// [technicianOff] lists the days a technician is not available (name → days).
/// [busy] holds jobs already assigned by hand (name → slots); the plan keeps clear of them.
WeekPlan planWeek({
  required List<WeekJob> jobs,
  required List<Technician> technicians,
  required Map<String, List<WeatherRow>> rowsBySite,
  required DateTime fromDay,
  int days = plannerDays,
  TaskRule? siteAccess,
  Map<String, Set<DateTime>> technicianOff = const {},
  Map<String, List<TimeSlot>> busy = const {},
}) {
  final dayList = [for (var i = 0; i < days; i++) fromDay.add(Duration(days: i))];

  // Site access is a daily authorisation per site, not a technician job.
  final access = <String, Map<DateTime, Decision?>>{};
  for (final siteId in {for (final j in jobs) j.site.id}) {
    access[siteId] = {
      for (final d in dayList) d: siteAccess == null ? null : _accessOn(rowsBySite[siteId] ?? const [], siteAccess, d),
    };
  }

  final work = [for (final j in jobs) if (j.task.id != siteAccessTaskId) j];
  work.sort((a, b) {
    final byPriority = (taskPriority[a.task.id] ?? 3).compareTo(taskPriority[b.task.id] ?? 3);
    if (byPriority != 0) return byPriority;
    final byLength = b.length.compareTo(a.length);
    if (byLength != 0) return byLength;
    final da = a.deadline ?? dayList.last, db = b.deadline ?? dayList.last;
    return da.compareTo(db);
  });

  final placed = <PlacedJob>[];
  final unplaced = <UnplacedJob>[];
  final okCache = <String, Set<int>>{};

  for (final job in work) {
    final rows = rowsBySite[job.site.id];
    if (rows == null || rows.isEmpty) {
      unplaced.add(UnplacedJob(job, 'No forecast for ${job.site.label} in these days.'));
      continue;
    }
    final skilled = [for (final c in technicians) if (c.canDo(job.task.id)) c];
    if (skilled.isEmpty) {
      unplaced.add(UnplacedJob(job, 'No technician has the skill for ${job.task.name.toLowerCase()}.'));
      continue;
    }
    final ok = okCache.putIfAbsent('${job.site.id}/${job.task.id}', () => suitableStepTimes(rows, job.task));

    TimeSlot? weatherOnly; // first slot the weather allows, technicians ignored
    PlacedJob? found;
    for (final day in dayList) {
      if (job.earliest != null && day.isBefore(job.earliest!)) continue;
      if (job.deadline != null && day.isAfter(job.deadline!)) break;
      final working = [for (final c in skilled) if (!(technicianOff[c.name]?.contains(day) ?? false)) c];
      final end = siteTimeToUtc(day, workEndMinutes);
      for (var start = siteTimeToUtc(day, workStartMinutes);
          !start.add(job.length).isAfter(end);
          start = start.add(forecastStep)) {
        final slot = TimeSlot(start, start.add(job.length));
        if (!_weatherHolds(ok, slot)) continue;
        weatherOnly ??= slot;
        final technician = _freestTechnician(working, slot, job.site.id, placed, busy);
        if (technician != null) {
          found = PlacedJob(job, technician, slot);
          break;
        }
      }
      if (found != null) break;
    }

    if (found != null) {
      placed.add(found);
    } else if (weatherOnly != null) {
      unplaced.add(UnplacedJob(
        job,
        'Weather fits ${formatDate(siteDay(weatherOnly.start))} ${formatSlot(weatherOnly.start, weatherOnly.end)}, '
        'but no technician with this skill is free.',
      ));
    } else {
      // Say when the job's own dates (earliest, deadline) are the reason.
      final dates = [
        if (job.earliest != null) 'from ${formatDate(job.earliest!)}',
        if (job.deadline != null) 'by ${formatDate(job.deadline!)}',
      ];
      final reason = _noWindowReason(job, rows, dayList);
      unplaced.add(UnplacedJob(job, dates.isEmpty ? reason : 'No safe window ${dates.join(' ')} (the job\'s dates). Whole week: $reason'));
    }
  }

  placed.sort((a, b) => a.slot.start.compareTo(b.slot.start));
  return WeekPlan(fromDay: fromDay, days: days, placed: placed, unplaced: unplaced, access: access);
}

bool _weatherHolds(Set<int> ok, TimeSlot slot) {
  for (var t = slot.start; t.isBefore(slot.end); t = t.add(forecastStep)) {
    if (!ok.contains(t.millisecondsSinceEpoch)) return false;
  }
  return true;
}

/// The free technician with the fewest hours planned so far, or null. A technician needs
/// [travelBetweenSites] between two jobs at different sites.
String? _freestTechnician(
  List<Technician> skilled,
  TimeSlot slot,
  String siteId,
  List<PlacedJob> placed,
  Map<String, List<TimeSlot>> busy,
) {
  String? best;
  Duration? bestHours;
  for (final c in skilled) {
    var free = !(busy[c.name] ?? const []).any((b) => b.overlaps(slot));
    var hours = Duration.zero;
    for (final p in placed) {
      if (p.technician != c.name) continue;
      hours += p.slot.duration;
      final gap = p.job.site.id == siteId ? Duration.zero : travelBetweenSites;
      final busy = TimeSlot(p.slot.start.subtract(gap), p.slot.end.add(gap));
      if (busy.overlaps(slot)) free = false;
    }
    if (free && (bestHours == null || hours < bestHours)) {
      best = c.name;
      bestHours = hours;
    }
  }
  return best;
}

/// Go when every limit holds for all of 08:00–17:00, No-Go otherwise,
/// null without data for that day.
Decision? _accessOn(List<WeatherRow> rows, TaskRule task, DateTime day) {
  final start = siteTimeToUtc(day, workStartMinutes), end = siteTimeToUtc(day, workEndMinutes);
  if (!rows.any((r) => !r.time.isBefore(start) && r.time.isBefore(end))) return null;
  return checkTask(
    rows: rows,
    task: task,
    site: const Site(id: '', label: '', lat: 0, lon: 0),
    plannedStart: start,
    required: end.difference(start),
    periodEnd: end,
  ).decision;
}

/// "No 5 h window at Natenstedt in the next 5 days. Closest: Tue 09:00–12:40
/// UTC, gusts above 12 m/s from 12:40."
String _noWindowReason(WeekJob job, List<WeatherRow> rows, List<DateTime> dayList) {
  TimeSlot? longest;
  List<StepCheck> longestChecks = const [];
  for (final day in dayList) {
    final checks = checkPeriod(rows, job.task, siteTimeToUtc(day, workStartMinutes), siteTimeToUtc(day, workEndMinutes));
    for (final w in suitableWindows(checks)) {
      if (longest == null || w.duration > longest.duration) {
        longest = w;
        longestChecks = checks;
      }
    }
  }
  final head = 'No ${formatDuration(job.length)} window at ${job.site.label} in the next ${dayList.length} days.';
  if (longest == null) return '$head No safe stretch at all in working hours.';
  final closest = '${formatDate(siteDay(longest.start))} ${formatSlot(longest.start, longest.end)}';
  StepCheck? breakStep;
  for (final c in longestChecks) {
    if (c.time == longest.end) breakStep = c;
  }
  if (breakStep == null || breakStep.ok) return '$head Closest: $closest, then working hours end.';
  final b = breakStep.breaches.first;
  final what = b.value == null
      ? '${b.rule.label.toLowerCase()} missing'
      : '${b.rule.label.toLowerCase()} ${b.rule.isUpperLimit ? 'above' : 'below'} ${formatNumber(b.rule.threshold)}${b.rule.unitSuffix}';
  return '$head Closest: $closest, $what from ${formatClockShort(longest.end)}.';
}

/// A short weather word for one day at [rows], e.g. "Gusty pm" or "Calm".
String weatherSummary(List<WeatherRow> rows, DateTime day) {
  final noon = siteTimeToUtc(day, 12 * 60 + 30);
  final start = siteTimeToUtc(day, workStartMinutes), end = siteTimeToUtc(day, workEndMinutes);
  var gustAm = false, gustPm = false, rain = false, lightning = false, ice = false;
  for (final r in rows) {
    if (r.time.isBefore(start) || !r.time.isBefore(end)) continue;
    final gusty = (r.values['wg_100m'] ?? 0) > 12;
    if (gusty && r.time.isBefore(noon)) gustAm = true;
    if (gusty && !r.time.isBefore(noon)) gustPm = true;
    if ((r.values['tp_1h'] ?? 0) >= 0.5) rain = true;
    if ((r.values['lpi'] ?? 0) > 0) lightning = true;
    if ((r.values['ia_bld1'] ?? 0) > 0) ice = true;
  }
  if (lightning) return 'Lightning';
  if (ice) return 'Icing';
  if (gustAm && gustPm) return 'Gusty';
  if (gustAm) return 'Gusty am';
  if (gustPm) return 'Gusty pm';
  if (rain) return 'Rain';
  return 'Calm';
}
