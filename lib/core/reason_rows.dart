// What the technician screen says about a check, in short structured pieces:
// one action line for the header, a title for the reason section, and a few
// rows (hazards, next safe window, values close to a limit).
//
// Built only from the engine's Assessment, so it never changes the decision.
// Times are working times: the night "latest start" and "must be down by"
// values from templateExplanation are left out on purpose.

import 'engine.dart';
import 'i18n.dart';
import 'format.dart';
import 'rules.dart';
import 'weather.dart' show WeatherRow;

enum ReasonKind {
  /// All limits hold.
  ok,

  /// A limit is broken.
  hazard,

  /// The next suitable slot.
  window,

  /// A value close to its limit inside the work slot.
  watch,

  /// Context, e.g. the longest safe stretch.
  info,
}

class ReasonRow {
  final ReasonKind kind;
  final String title;
  final String? detail;

  /// The part of [title] that carries the fact (e.g. "16.3 m/s"); the screen
  /// colours it by [kind]. Null when nothing needs emphasis.
  final String? emphasis;

  const ReasonRow(this.kind, this.title, [this.detail, this.emphasis]);

  @override
  String toString() => detail == null ? title : '$title ($detail)';
}

/// "below 12 m/s" or "above −5 °C".
String plainLimit(LimitRule r) {
  final word = switch (r.op) {
    Comparison.lt => t('below'),
    Comparison.le => t('at most'),
    Comparison.gt => t('above'),
    Comparison.ge => t('at least'),
  };
  return '$word ${formatNumber(r.threshold)}${r.unitSuffix}';
}

/// "08:00", or "Fri 6 Feb 08:00" when [time] is on another day than [ref].
String _clockOn(DateTime time, DateTime ref) =>
    siteDay(time) == siteDay(ref) ? formatClock(time) : formatDayTime(time);

/// The one line under the verdict that says what to do.
String actionLine(Assessment a) {
  // Non-breaking spaces keep "3 h" and "24 h" on one line.
  final need = formatDuration(a.required).replaceAll(' ', '\u00A0');
  switch (a.decision) {
    case Decision.go:
      final slot = a.workSlot!;
      return t('Work {start}–{end}', {'start': formatClock(slot.start), 'end': _clockOn(slot.end, slot.start)});
    case Decision.delay:
      final slot = a.workSlot!;
      return t('Start at {start} instead (until {end})',
          {'start': _clockOn(slot.start, a.plannedStart), 'end': _clockOn(slot.end, slot.start)});
    case Decision.noGo:
      // The technician check covers 24 h from the planned start; say so
      // briefly so the line fits under the verdict.
      final span = a.periodEnd.difference(a.plannedStart);
      return span == const Duration(hours: 24)
          ? t('No safe {need} window in the next 24\u00A0h', {'need': need})
          : t('No safe {need} window before {time}', {'need': need, 'time': formatDayTime(a.periodEnd)});
  }
}

/// Title of the reason section for this decision.
String reasonTitle(Assessment a) => switch (a.decision) {
  Decision.go => a.caution ? t('What to watch') : t('Why you can work'),
  Decision.delay => t('Why not at {time}', {'time': formatClock(a.plannedStart)}),
  Decision.noGo => t('Why it is not possible'),
};

ReasonRow _breachRow(LimitBreach b, DateTime at, DateTime ref) {
  final value = b.value;
  final shown = value == null
      ? null
      : '${formatNumber(value)}${b.rule.unitSuffix}';
  final title = shown == null
      ? t('{name}: no forecast value', {'name': b.rule.label})
      : '${b.rule.label} $shown';
  return ReasonRow(
    ReasonKind.hazard,
    title,
    t('Limit {limit} · at {time}', {'limit': plainLimit(b.rule), 'time': _clockOn(at, ref)}),
    shown,
  );
}

ReasonRow _watchRow(LimitMargin m) {
  final shown = '${formatNumber(m.worstValue)}${m.rule.unitSuffix}';
  return ReasonRow(
    ReasonKind.watch,
    t('{name} up to {value}', {'name': m.rule.label, 'value': shown}),
    t('Close to the limit ({limit}) at {time}', {'limit': plainLimit(m.rule), 'time': formatClock(m.worstTime)}),
    shown,
  );
}

/// The value furthest past [rule] in the checked period, or null.
double? _worstBreach(Assessment a, LimitRule rule) {
  double? worst;
  for (final c in a.checks) {
    for (final b in c.breaches) {
      final v = b.value;
      if (b.rule != rule || v == null) continue;
      final lower = rule.op == Comparison.lt || rule.op == Comparison.le;
      if (worst == null || (lower ? v > worst : v < worst)) worst = v;
    }
  }
  return worst;
}

/// The reason, as a few short rows.
List<ReasonRow> reasonRows(Assessment a) {
  final rows = <ReasonRow>[];
  final need = formatDuration(a.required);
  switch (a.decision) {
    case Decision.go:
      final slot = a.workSlot!;
      rows.add(
        ReasonRow(
          ReasonKind.ok,
          t('All {n} weather limits hold', {'n': a.task.limits.length}),
          '${formatClock(slot.start)}–${_clockOn(slot.end, slot.start)}',
        ),
      );
      final turn = a.windowEndBreach;
      // Only mention a change that comes within the working day.
      if (turn != null &&
          siteDay(turn.time) == siteDay(slot.start) &&
          turn.breaches.isNotEmpty) {
        final b = turn.breaches.first;
        rows.add(
          ReasonRow(
            ReasonKind.info,
            t('Weather turns at {time}', {'time': formatClock(turn.time)}),
            b.value == null
                ? t('{name}: no forecast value', {'name': b.rule.label})
                : t('{name} {value}, limit {limit}', {
                    'name': b.rule.label,
                    'value': '${formatNumber(b.value!)}${b.rule.unitSuffix}',
                    'limit': plainLimit(b.rule),
                  }),
          ),
        );
      }
      rows.addAll(a.tightMargins.map(_watchRow));
    case Decision.delay:
      final step = a.plannedBreach;
      if (step == null) {
        rows.add(
          ReasonRow(
            ReasonKind.info,
            t('The {need} slot from {time} does not fit', {'need': need, 'time': formatClock(a.plannedStart)}),
            t('It runs past the checked period'),
          ),
        );
      } else {
        rows.addAll(
          step.breaches
              .take(3)
              .map((b) => _breachRow(b, step.time, a.plannedStart)),
        );
      }
      final slot = a.workSlot!;
      rows.add(
        ReasonRow(
          ReasonKind.window,
          t('Next safe window'),
          '${_clockOn(slot.start, a.plannedStart)}–${_clockOn(slot.end, slot.start)}',
        ),
      );
      rows.addAll(a.tightMargins.map(_watchRow));
    case Decision.noGo:
      final longest = a.longestSafeStretch;
      rows.add(
        ReasonRow(
          ReasonKind.info,
          t('No safe {need} window', {'need': need}),
          longest == Duration.zero
              ? t('Not one safe 10-minute step until {time}', {'time': formatDayTime(a.periodEnd)})
              : t('Longest safe stretch: {time}', {'time': formatDuration(longest)}),
        ),
      );
      for (final e in a.breachTime.take(3)) {
        final worst = _worstBreach(a, e.key);
        final shown = worst == null
            ? null
            : '${formatNumber(worst)}${e.key.unitSuffix}';
        rows.add(
          ReasonRow(
            ReasonKind.hazard,
            shown == null
                ? t('{name}: no forecast value', {'name': e.key.label})
                : t('{name} up to {value}', {'name': e.key.label, 'value': shown}),
            t('Limit {limit} · broken for {time}', {'limit': plainLimit(e.key), 'time': formatDuration(e.value)}),
            shown,
          ),
        );
      }
  }
  return rows;
}

/// One weather limit over a checked period: the worst value, and when and
/// how long it breaks. For the "Weather vs. limits" table on the day screen.
class LimitSummary {
  final LimitRule rule;

  /// Furthest toward (or past) the limit: the highest value for an upper
  /// limit, the lowest for a lower one. Null when the forecast has none.
  final double? worst;
  final DateTime? worstTime;

  /// Total time the limit is broken, and the first and last broken step.
  final Duration broken;
  final DateTime? firstBreak;
  final DateTime? lastBreak;

  const LimitSummary({
    required this.rule,
    required this.worst,
    required this.worstTime,
    required this.broken,
    required this.firstBreak,
    required this.lastBreak,
  });

  bool get breaks => broken > Duration.zero || worst == null;

  /// Holds everywhere, but within 10 % of the limit somewhere.
  bool get tight => !breaks && rule.margin(worst!) < rule.tightBand;

  /// "too high" or "too low".
  String get breakWord => rule.isUpperLimit ? t('too high') : t('too low');
}

/// Every limit of [a]'s task over its checked period ([Assessment.plannedStart]
/// to [Assessment.periodEnd], or [from] to [to]), worst first: broken, then close, then fine.
/// Built from the same rows and limits as the verdict; it never changes it.
List<LimitSummary> limitSummaries(Assessment a, List<WeatherRow> rows, {DateTime? from, DateTime? to}) {
  final start = from ?? a.plannedStart;
  final end = to ?? a.periodEnd;
  final inPeriod = [
    for (final r in rows)
      if (!r.time.isBefore(start) && r.time.isBefore(end)) r,
  ];
  final out = <LimitSummary>[];
  for (final rule in a.task.limits) {
    double? worst;
    DateTime? worstTime, first, last;
    var brokenSteps = 0;
    for (final r in inPeriod) {
      final v = rule.valueIn(r.values);
      if (v == null || !rule.isSatisfied(v)) {
        brokenSteps++;
        first ??= r.time;
        last = r.time;
      }
      if (v != null && (worst == null || (rule.isUpperLimit ? v > worst : v < worst))) {
        worst = v;
        worstTime = r.time;
      }
    }
    out.add(LimitSummary(
      rule: rule,
      worst: worst,
      worstTime: worstTime,
      broken: forecastStep * brokenSteps,
      firstBreak: first,
      lastBreak: last,
    ));
  }
  int rank(LimitSummary s) => s.breaks ? 0 : (s.tight ? 1 : 2);
  out.sort((x, y) {
    final r = rank(x).compareTo(rank(y));
    return r != 0 ? r : y.broken.compareTo(x.broken);
  });
  return out;
}
