import 'engine.dart';
import 'format.dart';
import 'rules.dart';
import 'i18n.dart';

String describeBreach(LimitBreach breach) {
  final name = lowerName(breach.rule.label);
  final value = breach.value;
  if (value == null) return t('{name} has no forecast value', {'name': name});
  return t('{name} is {value} (limit {limit})',
      {'name': name, 'value': '${formatNumber(value)}${breach.rule.unitShown}', 'limit': breach.rule.limitShown});
}

/// The first two broken limits of [step], e.g. "wind gusts is 13 m/s (limit < 12 m/s)".
String describeStep(StepCheck step) {
  final parts = [for (final b in step.breaches.take(2)) describeBreach(b)];
  final more = step.breaches.length - parts.length;
  return parts.join(t(' and ')) + (more > 0 ? t(', plus {n} more', {'n': '$more'}) : '');
}

String describeDayOutlook(DayOutlook day) {
  final earliest = day.earliest;
  if (earliest == null) return '${formatDay(day.day)}: no window';
  if (day.plannedTimeSuitable) {
    return '${formatDay(day.day)}: suitable from ${formatClock(day.plannedStart)}';
  }
  return '${formatDay(day.day)}: first window ${formatSlot(earliest.start, earliest.end)}';
}

/// "3 h" or "3 h work + 20 min to get down".
String describeNeed(Assessment a) => a.descent == Duration.zero
    ? formatDuration(a.required)
    : '${formatDuration(a.required)} work + ${formatDuration(a.descent)} to get down';

/// Plain-English reason built only from the rule check. Works offline.
String templateExplanation(Assessment a) {
  final required = describeNeed(a);
  final text = StringBuffer();
  switch (a.decision) {
    case Decision.go:
      text.write(
        'All ${a.task.limits.length} weather limits hold for '
        '${formatSlot(a.workSlot!.start, a.workSlot!.end)}.',
      );
      final end = a.windowEndBreach;
      text.write(
        end == null
            ? ' Conditions stay suitable to the end of the assessed period.'
            : ' Conditions stay suitable until ${formatClock(end.time)}, '
                'when ${describeStep(end)}.',
      );
    case Decision.delay:
      final step = a.plannedBreach;
      text.write(
        step == null
            ? 'The planned $required slot from ${formatClock(a.plannedStart)} '
                'runs past the assessed period.'
            : 'Not from ${formatClock(a.plannedStart)}: at '
                '${formatClock(step.time)} ${describeStep(step)}.',
      );
      text.write(
        ' The first continuous $required window starts '
        '${formatDayTime(a.workSlot!.start)}.',
      );
    case Decision.noGo:
      text.write(
        'No continuous $required window between ${formatDayTime(a.plannedStart)} '
        'and ${formatDayTime(a.periodEnd)}.',
      );
      final top = a.breachTime.take(3).toList();
      if (top.isNotEmpty) {
        text.write(
          ' Limits broken most: '
          '${top.map((e) => '${e.key.label.toLowerCase()} ${e.key.limitText} '
              '(${formatDuration(e.value)})').join(', ')}.',
        );
      }
  }
  final down = a.mustBeDownBy;
  final latest = a.latestSafeStart;
  if (a.decision != Decision.noGo && down != null) {
    text.write(
      ' Latest safe start ${latest == null ? 'not limited' : '${formatClock(latest)}'}; '
      'must be down by ${formatClock(down)}.',
    );
  }
  if (a.caution) {
    final m = a.tightMargins.first;
    text.write(
      ' Tight margin: ${m.rule.label.toLowerCase()} reaches '
      '${formatNumber(m.worstValue)}${m.rule.unitSuffix} at '
      '${formatClock(m.worstTime)}, only '
      '${formatNumber(m.margin)}${m.rule.unitSuffix} inside the limit.',
    );
  }
  return text.toString();
}

/// Everything the language model may use, and nothing else.
Map<String, Object?> assessmentFacts(
  Assessment a, {
  Duration? climbDown,
  List<DayOutlook>? outlook,
}) {
  final slot = a.workSlot;
  final window = a.suitableWindow;
  final climbDownBy = climbDown == null ? null : a.climbDownBy(climbDown);
  return {
    'role': a.task.role.label,
    'task': a.task.label,
    'site': a.site.label,
    'decision': a.decision.label,
    if (a.latestSafeStart != null) 'latest_safe_start_utc': formatDayTime(a.latestSafeStart!),
    if (a.mustBeDownBy != null) 'must_be_down_by_utc': formatDayTime(a.mustBeDownBy!),
    if (a.descent > Duration.zero) 'time_to_get_down': formatDuration(a.descent),
    'caution_tight_margin': a.caution,
    'planned_start_utc': formatDayTime(a.plannedStart),
    'required_continuous_window': describeNeed(a),
    'assessed_until_utc': formatDayTime(a.periodEnd),
    'work_slot_utc': slot == null ? null : formatSlot(slot.start, slot.end),
    'conditions_suitable_until_utc':
        window == null || a.windowEndBreach == null ? null : formatDayTime(window.end),
    'what_breaks_at_window_end':
        a.windowEndBreach == null ? null : describeStep(a.windowEndBreach!),
    'problem_in_planned_slot':
        a.plannedBreach == null ? null : describeStep(a.plannedBreach!),
    if (climbDownBy != null) 'start_climb_down_by_utc': formatDayTime(climbDownBy),
    if (climbDown != null) 'assumed_climb_down_time': formatDuration(climbDown),
    'limits': [for (final l in a.task.limits) '${l.label} ${l.limitText}'],
    'closest_values_in_slot': [
      for (final m in a.margins)
        '${m.rule.label} ${formatNumber(m.worstValue)}${m.rule.unitSuffix} at '
            '${formatClock(m.worstTime)} (limit ${m.rule.limitText}'
            '${m.isTight ? ', tight' : ''})',
    ],
    'limits_broken_most': [
      for (final e in a.breachTime.take(3))
        '${e.key.label} ${e.key.limitText} for ${formatDuration(e.value)}',
    ],
    if (outlook != null)
      'same_task_by_day': [for (final d in outlook) describeDayOutlook(d)],
  };
}

/// Name of the limit that broke first, e.g. "wind gusts".
String? _mainHazard(Assessment a) {
  final step = a.plannedBreach ?? a.windowEndBreach;
  if (step != null && step.breaches.isNotEmpty) {
    return step.breaches.first.rule.label.toLowerCase();
  }
  final top = a.breachTime;
  return top.isEmpty ? null : top.first.key.label.toLowerCase();
}

/// Short alert that fits one SMS (160 characters), worded for [audience].
///
/// Technicians get what to do on site. The site manager gets the
/// scheduling consequence of the same forecast.
String alertText(Assessment a, {Duration? climbDown, Role audience = Role.technician}) {
  final slot = a.workSlot;
  final down = a.mustBeDownBy;
  final by = climbDown == null ? null : a.climbDownBy(climbDown);
  final hazard = _mainHazard(a);
  final because = hazard == null ? '' : ' ($hazard)';
  final window = a.suitableWindow;
  final String body;
  final String close;
  if (audience == Role.technician) {
    body = switch (a.decision) {
      Decision.go => 'work ${formatSlot(slot!.start, slot.end)}'
          '${by != null ? ', climb down by ${formatClock(by)}' : down != null ? ', down by ${formatClock(down)}' : ''}.',
      Decision.delay => 'do not start ${formatClock(a.plannedStart)}$because. '
          'Start ${formatDayTime(slot!.start)}.',
      Decision.noGo => 'do not start$because. No ${formatDuration(a.required)} window '
          'until ${formatDayTime(a.periodEnd)}.',
    };
    close = 'Supervisor confirms.';
  } else {
    body = switch (a.decision) {
      Decision.go => 'slot ${formatSlot(slot!.start, slot.end)} holds'
          '${window != null && a.windowEndBreach != null ? ' until ${formatClock(window.end)}' : ''}.',
      Decision.delay => 'planned ${formatClock(a.plannedStart)} fails$because. '
          'Reschedule to ${formatDayTime(slot!.start)}.',
      Decision.noGo => 'no ${formatDuration(a.required)} window until '
          '${formatDayTime(a.periodEnd)}$because. Reassign the job.',
    };
    close = 'Confirm with the technician.';
  }
  final text = 'WeDriGo ${a.decision.label.toUpperCase()}'
      '${a.caution ? ' (tight)' : ''} ${a.task.label}, ${a.site.label}: '
      '$body $close';
  return text.length <= 160 ? text : '${text.substring(0, 157)}...';
}

// ---------------------------------------------------------------------------
// Short texts for the result screens. UTC times, organisers' rule only.
// ---------------------------------------------------------------------------

/// "Wind gusts ≥ 12 m/s": what it means for a limit to break.
String brokenLimitText(LimitRule rule) {
  final sign = switch (rule.op) {
    Comparison.lt => '≥',
    Comparison.le => '>',
    Comparison.gt => '≤',
    Comparison.ge => '<',
  };
  return '${rule.label} $sign\u00A0${formatNumber(rule.threshold)}${rule.unitShown}';
}

/// "Wind gusts too high from 13:30": weather that turns after a work slot.
String turnText(StepCheck turn) {
  final rule = turn.breaches.first.rule;
  return '${rule.label} ${breakWord(rule)} from ${formatClock(turn.time)}';
}

/// "too high" for an upper limit, "too low" for a lower one.
String breakWord(LimitRule rule) => rule.isUpperLimit ? t('too high') : t('too low');

/// "wind gusts: 13 m/s (limit < 12 m/s)" for the first broken limit.
String _firstBreach(StepCheck step) {
  final b = step.breaches.first;
  final value = b.value;
  final name = lowerName(b.rule.label);
  if (value == null) return t('there is no forecast for {name}', {'name': name});
  return t('{name}: {value} (limit {limit})',
      {'name': name, 'value': '${formatNumber(value)}${b.rule.unitShown}', 'limit': b.rule.limitShown});
}

/// "12:30", or "Thu 12:30" when it is not on the planned day.
String _clockOrDay(DateTime time, DateTime reference) =>
    siteDay(time) == siteDay(reference) ? formatClock(time) : formatDayTime(time);

/// The "Why" text on the result screen.
/// The nearby weather check's finding, e.g. "At 16:20, wind gusts is
/// 13 m/s (limit < 12 m/s), within 4 h after the 11:00–13:00 slot."
String bufferWarning(BufferCheck c) {
  final slot = formatSlot(c.slot.start, c.slot.end);
  final hours = managerWeatherBuffer.inHours;
  switch (c.status) {
    case BufferStatus.breached:
      final b = c.breach!;
      return 'At ${formatClock(b.time)}, ${describeStep(b)}, '
          'within $hours h ${c.breachBefore ? 'before' : 'after'} the $slot slot.';
    case BufferStatus.unverified:
      return 'Could not verify the $hours-hour buffer around $slot: '
          'no forecast data at ${formatClock(c.missingAt!)}.';
    case BufferStatus.clear:
      return '';
  }
}

/// One short line for the week view, e.g. "Wind gusts at 16:20, 4 h buffer".
String bufferShort(BufferCheck c) {
  final hours = managerWeatherBuffer.inHours;
  return switch (c.status) {
    BufferStatus.breached =>
      '${c.breach!.breaches.first.rule.label} at ${formatClock(c.breach!.time)}, within $hours h',
    BufferStatus.unverified => 'Could not verify the $hours h buffer',
    BufferStatus.clear => '',
  };
}

String whyText(Assessment a) {
  final base = _whyText(a, formatDuration(a.required));
  final buffer = a.buffer;
  // The nearby weather check is a warning only; it never changes the verdict.
  return buffer == null ? base : '$base ${bufferWarning(buffer)}';
}

String _whyText(Assessment a, String need) {
  switch (a.decision) {
    case Decision.go:
      final slot = a.workSlot!;
      final end = a.windowEndBreach;
      final later = end == null
          ? ''
          : t(' Later, at {time}, {breach}.', {'time': _clockOrDay(end.time, slot.start), 'breach': _firstBreach(end)});
      return t('All {n} limits hold from {start} to {end}.', {
            'n': a.task.limits.length,
            'start': formatClock(slot.start),
            'end': formatClock(slot.end),
          }) +
          later;
    case Decision.delay:
      final step = a.plannedBreach;
      final slot = a.workSlot!;
      final why = step == null
          ? t('The {need} window from {time} does not fit.', {'need': need, 'time': formatClock(a.plannedStart)})
          : t('At {time}, {breach}.', {'time': _clockOrDay(step.time, a.plannedStart), 'breach': _firstBreach(step)});
      return t('{why} The first {need} window with all limits holding starts at {time}.',
          {'why': why, 'need': need, 'time': _clockOrDay(slot.start, a.plannedStart)});
    case Decision.noGo:
      final top = [for (final e in a.breachTime.take(2)) lowerName(e.key.label)];
      final longest = a.longestSafeStretch;
      final what = top.isEmpty ? t('the weather') : lowerName(_joinAnd(top));
      if (longest == Duration.zero) {
        return t('No safe {need} stretch: {what} outside the limits the whole time.', {'need': need, 'what': what});
      }
      return t('The longest safe stretch is {longest}, but the task needs {need}. {what} outside the limits the rest of the time.',
          {'longest': formatDuration(longest), 'need': need, 'what': _joinAnd([what])});
  }
}

String _joinAnd(List<String> parts) {
  final text = parts.length < 2 ? parts.join() : '${parts.first}${t(' and ')}${parts.last}';
  return text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);
}

/// One short line for a day in the manager's week view.
String dayReason(Assessment a) {
  final buffer = a.buffer;
  if (buffer != null) return bufferShort(buffer);
  switch (a.decision) {
    case Decision.go:
      final end = a.windowEndBreach;
      return end == null
          ? t('All limits hold')
          : t('Until {time}, then {name} {verb}', {
              'time': formatClock(end.time),
              'name': lowerName(end.breaches.first.rule.label),
              'verb': breakWord(end.breaches.first.rule),
            });
    case Decision.delay:
      final step = a.plannedBreach;
      if (step == null) return t('Later start');
      final rule = step.breaches.first.rule;
      return t('{name} {verb} at {time}', {'name': rule.label, 'verb': breakWord(rule), 'time': formatClock(step.time)});
    case Decision.noGo:
      final top = a.breachTime;
      return top.isEmpty ? t('No suitable window') : brokenLimitText(top.first.key);
  }
}

/// The amber note under a Go, for example:
/// "Wind gusts: 13.2 m/s at 19:30, 2 h 30 min after your work ends.
/// Forecasts this far ahead can shift. Check again before going up."
String driftText(StepCheck step, TimeSlot work) {
  final b = step.breaches.first;
  final value = b.value == null ? t('no forecast') : '${formatNumber(b.value!)}${b.rule.unitSuffix}';
  final when = step.time.isBefore(work.start)
      ? t('{time} before your work starts', {'time': formatDuration(work.start.difference(step.time))})
      : t('{time} after your work ends', {'time': formatDuration(step.time.difference(work.end))});
  return t('{name}: {value} at {time}, {when}. Forecasts this far ahead can shift. Check again before going up.',
      {'name': b.rule.label, 'value': value, 'time': formatClock(step.time), 'when': when});
}
