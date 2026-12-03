import 'engine.dart';
import 'format.dart';
import 'region.dart';
import 'rules.dart';

String describeBreach(LimitBreach breach) {
  final name = breach.rule.label.toLowerCase();
  final value = breach.value;
  if (value == null) return '$name has no forecast value';
  return '$name is ${formatNumber(value)}${breach.rule.unitShown} '
      '(limit ${breach.rule.limitShown})';
}

/// A limit exceeded near the site, e.g. "At Thu 5 Feb 14:20, 31 km west of
/// the site (upstream), wind gusts is 13 m/s (limit <= 12 m/s)."
String describeRegionWarning(RegionWarning w) {
  final where = w.distanceKm < 1.5
      ? 'at the site'
      : '${w.distanceKm.round()} km ${compassName(w.bearing)} of the site';
  final area = switch (w.area) {
    RegionArea.upstream => ' (upstream)',
    RegionArea.aroundForIcing => '',
  };
  return 'At ${formatDayTime(w.step.time)}, $where$area, ${describeStep(w.step)}.';
}

/// The first two broken limits of [step], e.g. "wind gusts is 13 m/s (limit < 12 m/s)".
String describeStep(StepCheck step) {
  final parts = [for (final b in step.breaches.take(2)) describeBreach(b)];
  final more = step.breaches.length - parts.length;
  return parts.join(' and ') + (more > 0 ? ', plus $more more' : '');
}

String describeDayOutlook(DayOutlook day) {
  final earliest = day.earliest;
  if (earliest == null) return '${formatDay(day.day)}: no window';
  final tentative = day.tentative
      ? ' (tentative, re-check at the next forecast run)'
      : '';
  if (day.plannedTimeSuitable) {
    return '${formatDay(day.day)}: suitable from ${formatClock(day.plannedStart)}$tentative';
  }
  return '${formatDay(day.day)}: first window ${formatSlot(earliest.start, earliest.end)}$tentative';
}

/// "3 h" or "3 h work + 20 min to get down".
String describeNeed(Assessment a) => a.descent == Duration.zero
    ? formatDuration(a.required)
    : '${formatDuration(a.required)} work + ${formatDuration(a.descent)} to get down';

/// "Stricter than the organiser rule (Go): wind gust at 50 m ..." or null.
String? describeTightening(Assessment a) {
  if (!a.tightened) return null;
  final why = a.tightenedBy.isEmpty
      ? 'WeDriGo safety checks'
      : a.tightenedBy.join(' and ');
  return 'Stricter than the organiser rule (${a.organiserDecision!.label}) because of $why.';
}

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
  final tight = describeTightening(a);
  if (tight != null) text.write(' $tight');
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
    if (a.organiserDecision != null)
      'organiser_rule_decision': a.organiserDecision!.label,
    if (a.tightenedBy.isNotEmpty) 'made_stricter_by': a.tightenedBy,
    if (a.latestSafeStart != null)
      'latest_safe_start_utc': formatDayTime(a.latestSafeStart!),
    if (a.mustBeDownBy != null)
      'must_be_down_by_utc': formatDayTime(a.mustBeDownBy!),
    if (a.descent > Duration.zero)
      'time_to_get_down': formatDuration(a.descent),
    'caution_tight_margin': a.caution,
    'planned_start_utc': formatDayTime(a.plannedStart),
    'required_continuous_window': describeNeed(a),
    'assessed_until_utc': formatDayTime(a.periodEnd),
    'work_slot_utc': slot == null ? null : formatSlot(slot.start, slot.end),
    'conditions_suitable_until_utc': window == null || a.windowEndBreach == null
        ? null
        : formatDayTime(window.end),
    'what_breaks_at_window_end': a.windowEndBreach == null
        ? null
        : describeStep(a.windowEndBreach!),
    'problem_in_planned_slot': a.plannedBreach == null
        ? null
        : describeStep(a.plannedBreach!),
    if (climbDownBy != null)
      'start_climb_down_by_utc': formatDayTime(climbDownBy),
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
String alertText(
  Assessment a, {
  Duration? climbDown,
  Role audience = Role.technician,
}) {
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
      Decision.go =>
        'work ${formatSlot(slot!.start, slot.end)}'
            '${by != null
                ? ', climb down by ${formatClock(by)}'
                : down != null
                ? ', down by ${formatClock(down)}'
                : ''}.',
      Decision.delay =>
        'do not start ${formatClock(a.plannedStart)}$because. '
            'Start ${formatDayTime(slot!.start)}.',
      Decision.noGo =>
        'do not start$because. No ${formatDuration(a.required)} window '
            'until ${formatDayTime(a.periodEnd)}.',
    };
    close = 'Supervisor confirms.';
  } else {
    body = switch (a.decision) {
      Decision.go =>
        'slot ${formatSlot(slot!.start, slot.end)} holds'
            '${window != null && a.windowEndBreach != null ? ' until ${formatClock(window.end)}' : ''}.',
      Decision.delay =>
        'planned ${formatClock(a.plannedStart)} fails$because. '
            'Reschedule to ${formatDayTime(slot!.start)}.',
      Decision.noGo =>
        'no ${formatDuration(a.required)} window until '
            '${formatDayTime(a.periodEnd)}$because. Reassign the job.',
    };
    close = 'Confirm with the technician.';
  }
  final text =
      'WeDriGo ${a.decision.label.toUpperCase()}'
      '${a.caution ? ' (tight)' : ''} ${a.task.label}, ${a.site.label}: '
      '$body $close';
  return text.length <= 160 ? text : '${text.substring(0, 157)}...';
}

// ---------------------------------------------------------------------------
// Short texts for the result screens. Local times, organisers' rule only.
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

/// What a broken limit means, in plain words and without numbers:
/// "the wind gusts get stronger", "it gets too cold".
String plainChange(LimitRule rule) {
  final v = rule.variable;
  if (v.startsWith('wg')) return 'the wind gusts get stronger';
  if (v.startsWith('ws')) return 'the wind gets stronger';
  if (v == 'lpi') return 'thunderstorms become likely';
  if (v.startsWith('tp')) return 'the rain gets heavier';
  if (v.startsWith('ia')) return 'ice builds up on the blades';
  if (v.startsWith('t_')) {
    return rule.isUpperLimit ? 'it gets too hot' : 'it gets too cold';
  }
  if (v.startsWith('r_')) return 'the air gets very damp';
  return '${rule.label.toLowerCase()} gets ${breakWord(rule)}';
}

/// What breaks a limit, as a plain noun phrase: "strong wind gusts".
String _plainHazard(LimitRule rule) {
  final v = rule.variable;
  if (v.startsWith('wg')) return 'strong wind gusts';
  if (v.startsWith('ws')) return 'strong wind';
  if (v == 'lpi') return 'thunderstorms';
  if (v.startsWith('tp')) return 'heavy rain';
  if (v.startsWith('ia')) return 'ice on the turbines';
  if (v.startsWith('t_')) {
    return rule.isUpperLimit ? 'very hot weather' : 'very cold weather';
  }
  if (v.startsWith('r_')) return 'very damp air';
  return '${rule.label.toLowerCase()} ${breakWord(rule)}';
}

/// Weather around the site, for the yellow box, in plain words without
/// values, limits or distances: "Strong wind gusts west of the site may
/// reach it around Thu 5 Feb 14:20."
String plainRegionWarning(RegionWarning w) {
  final hazards = <String>[];
  for (final b in w.step.breaches) {
    final h = _plainHazard(b.rule);
    if (!hazards.contains(h)) hazards.add(h);
  }
  final what = hazards.length == 1
      ? hazards.single
      : '${hazards.sublist(0, hazards.length - 1).join(', ')} and ${hazards.last}';
  final when = formatDayTime(w.step.time);
  final String text;
  if (w.distanceKm < 1.5) {
    text = '$what at the site around $when.';
  } else if (w.area == RegionArea.upstream) {
    text =
        '$what ${compassName(w.bearing)} of the site may reach it around $when.';
  } else {
    text = '$what near the site around $when.';
  }
  return '${text[0].toUpperCase()}${text.substring(1)}';
}

/// The weather turning soon after the work, for the yellow box: "The wind
/// gusts get stronger soon after the work ends." No values or limits.
String afterWorkText(StepCheck turn, DateTime slotEnd) {
  final changes = <String>[];
  for (final b in turn.breaches) {
    final c = plainChange(b.rule);
    if (!changes.contains(c)) changes.add(c);
  }
  final what = changes.length == 1
      ? changes.single
      : '${changes.sublist(0, changes.length - 1).join(', ')} and ${changes.last}';
  final when = turn.time.difference(slotEnd) <= const Duration(minutes: 30)
      ? 'right after the work ends'
      : 'soon after the work ends';
  return '${what[0].toUpperCase()}${what.substring(1)} $when. '
      'Finish on time.';
}

/// "too high" for an upper limit, "too low" for a lower one.
String breakWord(LimitRule rule) => rule.isUpperLimit ? 'too high' : 'too low';

/// "wind gusts: 13 m/s (limit < 12 m/s)" for the first broken limit.
String _firstBreach(StepCheck step) {
  final b = step.breaches.first;
  final value = b.value;
  final name = b.rule.label.toLowerCase();
  if (value == null) return 'there is no forecast for $name';
  return '$name: ${formatNumber(value)}${b.rule.unitShown} '
      '(limit ${b.rule.limitShown})';
}

/// "12:30", or "Thu 12:30" when it is not on the planned day.
String _clockOrDay(DateTime time, DateTime reference) =>
    siteDay(time) == siteDay(reference)
    ? formatClock(time)
    : formatDayTime(time);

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
  if (a.nearbyWeatherBlocked) {
    return 'Nearby weather rules out every otherwise suitable slot during working hours.';
  }
  final need = formatDuration(a.required);
  final buffer = a.buffer;
  if (buffer != null && buffer.status == BufferStatus.breached) {
    final hours = managerWeatherBuffer.inHours;
    final warning = bufferWarning(buffer);
    final slot = a.workSlot;
    if (slot == null) {
      return '$warning No $need window in working hours has every limit holding '
          'during the work and $hours h before and after it.';
    }
    return '$warning The first $need window with every limit holding during the work '
        'and $hours h before and after it starts at ${_clockOrDay(slot.start, a.plannedStart)}.';
  }
  final base = _whyText(a, need);
  return buffer == null ? base : '$base ${bufferWarning(buffer)}';
}

String _whyText(Assessment a, String need) {
  switch (a.decision) {
    case Decision.go:
      final slot = a.workSlot!;
      final end = a.windowEndBreach;
      return 'All ${a.task.organiserRule.limits.length} limits hold from '
          '${formatClock(slot.start)} to ${formatClock(slot.end)}.'
          '${end == null ? '' : ' Later, at ${_clockOrDay(end.time, slot.start)}, ${_firstBreach(end)}.'}';
    case Decision.delay:
      final step = a.plannedBreach;
      final slot = a.workSlot!;
      final why = step == null
          ? 'The $need window from ${formatClock(a.plannedStart)} does not fit.'
          : 'At ${_clockOrDay(step.time, a.plannedStart)}, ${_firstBreach(step)}.';
      return '$why The first $need window with all limits holding starts at '
          '${_clockOrDay(slot.start, a.plannedStart)}.';
    case Decision.noGo:
      final top = [
        for (final e in a.breachTime.take(2)) e.key.label.toLowerCase(),
      ];
      final longest = a.longestSafeStretch;
      final what = top.isEmpty ? 'the weather' : _joinAnd(top).toLowerCase();
      final stays = top.length == 2 ? 'stay' : 'stays';
      if (longest == Duration.zero) {
        return 'No safe $need stretch: $what $stays outside the limits the whole time.';
      }
      return 'The longest safe stretch is ${formatDuration(longest)}, but the task needs $need. '
          '${_joinAnd([what])} $stays outside the limits the rest of the time.';
  }
}

String _joinAnd(List<String> parts) {
  final text = parts.length < 2
      ? parts.join()
      : '${parts.first} and ${parts.last}';
  return text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);
}

/// One short line for a day in the manager's week view.
String dayReason(Assessment a) {
  if (a.nearbyWeatherBlocked) return 'Nearby weather blocks every slot';
  final buffer = a.buffer;
  if (buffer != null) return bufferShort(buffer);
  switch (a.decision) {
    case Decision.go:
      final end = a.windowEndBreach;
      return end == null
          ? 'All limits hold'
          : 'Until ${formatClock(end.time)}, then ${end.breaches.first.rule.label.toLowerCase()} '
                '${breakWord(end.breaches.first.rule)}';
    case Decision.delay:
      final step = a.plannedBreach;
      if (step == null) return 'Later start';
      final rule = step.breaches.first.rule;
      return '${rule.label} ${breakWord(rule)} at ${formatClock(step.time)}';
    case Decision.noGo:
      final top = a.breachTime;
      return top.isEmpty
          ? 'No suitable window'
          : brokenLimitText(top.first.key);
  }
}
