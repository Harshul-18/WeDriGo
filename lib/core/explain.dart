import 'engine.dart';
import 'format.dart';
import 'region.dart';
import 'rules.dart';
import '../l10n/tr.dart';

String describeBreach(LimitBreach breach) {
  final name = inSentence(breach.rule.label);
  final value = breach.value;
  if (value == null) return trf('{0} has no forecast value', [name]);
  return trf('{0} is {1}{2} (limit {3})', [name, formatNumber(value), breach.rule.unitShown, breach.rule.limitShown]);
}

/// A limit exceeded near the site, e.g. "At Thu 5 Feb 14:20, 31 km west of
/// the site (upstream), wind gusts is 13 m/s (limit <= 12 m/s)."
String describeRegionWarning(RegionWarning w) {
  final where = w.distanceKm < 1.5
      ? tr('at the site')
      : trf('{0} km {1} of the site', [w.distanceKm.round(), compassName(w.bearing)]);
  final area = switch (w.area) {
    RegionArea.upstream => tr(' (upstream)'),
    RegionArea.aroundForIcing => '',
  };
  return trf('At {0}, {1}{2}, {3}.', [formatDayTime(w.step.time), where, area, describeStep(w.step)]);
}

/// The first two broken limits of [step], e.g. "wind gusts is 13 m/s (limit < 12 m/s)".
String describeStep(StepCheck step) {
  final parts = [for (final b in step.breaches.take(2)) describeBreach(b)];
  final more = step.breaches.length - parts.length;
  return parts.join(tr(' and ')) + (more > 0 ? trf(', plus {0} more', [more]) : '');
}

String describeDayOutlook(DayOutlook day) {
  final earliest = day.earliest;
  if (earliest == null) return trf('{0}: no window', [formatDay(day.day)]);
  final tentative = day.tentative
      ? tr(' (tentative, re-check at the next forecast run)')
      : '';
  if (day.plannedTimeSuitable) {
    return trf('{0}: suitable from {1}{2}', [formatDay(day.day), formatClock(day.plannedStart), tentative]);
  }
  return trf('{0}: first window {1}{2}', [formatDay(day.day), formatSlot(earliest.start, earliest.end), tentative]);
}

/// "3 h" or "3 h work + 20 min to get down".
String describeNeed(Assessment a) => a.descent == Duration.zero
    ? formatDuration(a.required)
    : trf('{0} work + {1} to get down', [formatDuration(a.required), formatDuration(a.descent)]);

/// "Stricter than the organiser rule (Go): wind gust at 50 m ..." or null.
String? describeTightening(Assessment a) {
  if (!a.tightened) return null;
  final why = a.tightenedBy.isEmpty
      ? tr('WeDriGo safety checks')
      : a.tightenedBy.join(tr(' and '));
  return trf('Stricter than the organiser rule ({0}) because of {1}.', [tr(a.organiserDecision!.label), why]);
}

/// Plain-English reason built only from the rule check. Works offline.
String templateExplanation(Assessment a) {
  final required = describeNeed(a);
  final text = StringBuffer();
  switch (a.decision) {
    case Decision.go:
      text.write(
        trf('All {0} weather limits hold for {1}.', [a.task.limits.length, formatSlot(a.workSlot!.start, a.workSlot!.end)]),
      );
      final end = a.windowEndBreach;
      text.write(
        end == null
            ? tr(' Conditions stay suitable to the end of the assessed period.')
            : trf(' Conditions stay suitable until {0}, when {1}.', [formatClock(end.time), describeStep(end)]),
      );
    case Decision.delay:
      final step = a.plannedBreach;
      text.write(
        step == null
            ? trf('The planned {0} slot from {1} runs past the assessed period.', [required, formatClock(a.plannedStart)])
            : trf('Not from {0}: at {1} {2}.', [formatClock(a.plannedStart), formatClock(step.time), describeStep(step)]),
      );
      text.write(
        trf(' The first continuous {0} window starts {1}.', [required, formatDayTime(a.workSlot!.start)]),
      );
    case Decision.noGo:
      text.write(
        trf('No continuous {0} window between {1} and {2}.', [required, formatDayTime(a.plannedStart), formatDayTime(a.periodEnd)]),
      );
      final top = a.breachTime.take(3).toList();
      if (top.isNotEmpty) {
        text.write(
          trf(' Limits broken most: {0}.', [top.map((e) => '${inSentence(e.key.label)} ${e.key.limitText} '
              '(${formatDuration(e.value)})').join(', ')]),
        );
      }
  }
  final down = a.mustBeDownBy;
  final latest = a.latestSafeStart;
  if (a.decision != Decision.noGo && down != null) {
    text.write(
      trf(' Latest safe start {0}; must be down by {1}.', [latest == null ? tr('not limited') : '${formatClock(latest)}', formatClock(down)]),
    );
  }
  final tight = describeTightening(a);
  if (tight != null) text.write(' $tight');
  if (a.caution) {
    final m = a.tightMargins.first;
    text.write(
      trf(' Tight margin: {0} reaches {1}{2} at {3}, only {4}{5} inside the limit.', [inSentence(m.rule.label), formatNumber(m.worstValue), m.rule.unitSuffix, formatClock(m.worstTime), formatNumber(m.margin), m.rule.unitSuffix]),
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
        trf('{0} {1}{2} at {3} (limit {4}{5})', [m.rule.label, formatNumber(m.worstValue), m.rule.unitSuffix, formatClock(m.worstTime), m.rule.limitText, m.isTight ? tr(', tight') : '']),
    ],
    'limits_broken_most': [
      for (final e in a.breachTime.take(3))
        trf('{0} {1} for {2}', [e.key.label, e.key.limitText, formatDuration(e.value)]),
    ],
    if (outlook != null)
      'same_task_by_day': [for (final d in outlook) describeDayOutlook(d)],
  };
}

/// Name of the limit that broke first, e.g. "wind gusts".
String? _mainHazard(Assessment a) {
  final step = a.plannedBreach ?? a.windowEndBreach;
  if (step != null && step.breaches.isNotEmpty) {
    return inSentence(step.breaches.first.rule.label);
  }
  final top = a.breachTime;
  return top.isEmpty ? null : inSentence(top.first.key.label);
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
        trf('work {0}{1}.', [formatSlot(slot!.start, slot.end), by != null
                ? trf(', climb down by {0}', [formatClock(by)])
                : down != null
                ? trf(', down by {0}', [formatClock(down)])
                : '']),
      Decision.delay =>
        trf('do not start {0}{1}. Start {2}.', [formatClock(a.plannedStart), because, formatDayTime(slot!.start)]),
      Decision.noGo =>
        trf('do not start{0}. No {1} window until {2}.', [because, formatDuration(a.required), formatDayTime(a.periodEnd)]),
    };
    close = tr('Supervisor confirms.');
  } else {
    body = switch (a.decision) {
      Decision.go =>
        trf('slot {0} holds{1}.', [formatSlot(slot!.start, slot.end), window != null && a.windowEndBreach != null ? trf(' until {0}', [formatClock(window.end)]) : '']),
      Decision.delay =>
        trf('planned {0} fails{1}. Reschedule to {2}.', [formatClock(a.plannedStart), because, formatDayTime(slot!.start)]),
      Decision.noGo =>
        trf('no {0} window until {1}{2}. Reassign the job.', [formatDuration(a.required), formatDayTime(a.periodEnd), because]),
    };
    close = tr('Confirm with the technician.');
  }
  final text =
      trf('WeDriGo {0}{1} {2}, {3}: {4} {5}', [tr(a.decision.label.toUpperCase()), a.caution ? tr(' (tight)') : '', a.task.label, a.site.label, body, close]);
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
  return trf('{0} {1} from {2}', [rule.label, breakWord(rule), formatClock(turn.time)]);
}

/// What a broken limit means, in plain words and without numbers:
/// "the wind gusts get stronger", "it gets too cold".
String plainChange(LimitRule rule) {
  final v = rule.variable;
  if (v.startsWith('wg')) return tr('the wind gusts get stronger');
  if (v.startsWith('ws')) return tr('the wind gets stronger');
  if (v == 'lpi') return tr('thunderstorms become likely');
  if (v.startsWith('tp')) return tr('the rain gets heavier');
  if (v.startsWith('ia')) return tr('ice builds up on the blades');
  if (v.startsWith('t_')) {
    return rule.isUpperLimit ? tr('it gets too hot') : tr('it gets too cold');
  }
  if (v.startsWith('r_')) return tr('the air gets very damp');
  return trf('{0} gets {1}', [inSentence(rule.label), breakWord(rule)]);
}

/// What breaks a limit, as a plain noun phrase: "strong wind gusts".
String _plainHazard(LimitRule rule) {
  final v = rule.variable;
  if (v.startsWith('wg')) return tr('strong wind gusts');
  if (v.startsWith('ws')) return tr('strong wind');
  if (v == 'lpi') return tr('thunderstorms');
  if (v.startsWith('tp')) return tr('heavy rain');
  if (v.startsWith('ia')) return tr('ice on the turbines');
  if (v.startsWith('t_')) {
    return rule.isUpperLimit ? tr('very hot weather') : tr('very cold weather');
  }
  if (v.startsWith('r_')) return tr('very damp air');
  return '${inSentence(rule.label)} ${breakWord(rule)}';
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
      : trf('{0} and {1}', [hazards.sublist(0, hazards.length - 1).join(', '), hazards.last]);
  final when = formatDayTime(w.step.time);
  final String text;
  if (w.distanceKm < 1.5) {
    text = trf('{0} at the site around {1}.', [what, when]);
  } else if (w.area == RegionArea.upstream) {
    text =
        trf('{0} {1} of the site may reach it around {2}.', [what, compassName(w.bearing), when]);
  } else {
    text = trf('{0} near the site around {1}.', [what, when]);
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
      : trf('{0} and {1}', [changes.sublist(0, changes.length - 1).join(', '), changes.last]);
  final when = turn.time.difference(slotEnd) <= const Duration(minutes: 30)
      ? tr('right after the work ends')
      : tr('soon after the work ends');
  return trf('{0}{1} {2}. Finish on time.', [what[0].toUpperCase(), what.substring(1), when]);
}

/// "too high" for an upper limit, "too low" for a lower one.
String breakWord(LimitRule rule) => rule.isUpperLimit ? tr('too high') : tr('too low');

/// "wind gusts: 13 m/s (limit < 12 m/s)" for the first broken limit.
String _firstBreach(StepCheck step) {
  final b = step.breaches.first;
  final value = b.value;
  final name = inSentence(b.rule.label);
  if (value == null) return trf('there is no forecast for {0}', [name]);
  return trf('{0}: {1}{2} (limit {3})', [name, formatNumber(value), b.rule.unitShown, b.rule.limitShown]);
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
      return trf('At {0}, {1}, within {2} h {3} the {4} slot.', [formatClock(b.time), describeStep(b), hours, c.breachBefore ? tr('before') : tr('after'), slot]);
    case BufferStatus.unverified:
      return trf('Could not verify the {0}-hour buffer around {1}: no forecast data at {2}.', [hours, slot, formatClock(c.missingAt!)]);
    case BufferStatus.clear:
      return '';
  }
}

/// One short line for the week view, e.g. "Wind gusts at 16:20, 4 h buffer".
String bufferShort(BufferCheck c) {
  final hours = managerWeatherBuffer.inHours;
  return switch (c.status) {
    BufferStatus.breached =>
      trf('{0} at {1}, within {2} h', [c.breach!.breaches.first.rule.label, formatClock(c.breach!.time), hours]),
    BufferStatus.unverified => trf('Could not verify the {0} h buffer', [hours]),
    BufferStatus.clear => '',
  };
}

String whyText(Assessment a) {
  if (a.nearbyWeatherBlocked) {
    return tr('Nearby weather rules out every otherwise suitable slot during working hours.');
  }
  final need = formatDuration(a.required);
  final buffer = a.buffer;
  if (buffer != null && buffer.status == BufferStatus.breached) {
    final hours = managerWeatherBuffer.inHours;
    final warning = bufferWarning(buffer);
    final slot = a.workSlot;
    if (slot == null) {
      return trf('{0} No {1} window in working hours has every limit holding during the work and {2} h before and after it.', [warning, need, hours]);
    }
    return trf('{0} The first {1} window with every limit holding during the work and {2} h before and after it starts at {3}.', [warning, need, hours, _clockOrDay(slot.start, a.plannedStart)]);
  }
  final base = _whyText(a, need);
  return buffer == null ? base : '$base ${bufferWarning(buffer)}';
}

String _whyText(Assessment a, String need) {
  switch (a.decision) {
    case Decision.go:
      final slot = a.workSlot!;
      final end = a.windowEndBreach;
      return trf('All {0} limits hold from {1} to {2}.{3}', [a.task.organiserRule.limits.length, formatClock(slot.start), formatClock(slot.end), end == null ? '' : trf(' Later, at {0}, {1}.', [_clockOrDay(end.time, slot.start), _firstBreach(end)])]);
    case Decision.delay:
      final step = a.plannedBreach;
      final slot = a.workSlot!;
      final why = step == null
          ? trf('The {0} window from {1} does not fit.', [need, formatClock(a.plannedStart)])
          : trf('At {0}, {1}.', [_clockOrDay(step.time, a.plannedStart), _firstBreach(step)]);
      return trf('{0} The first {1} window with all limits holding starts at {2}.', [why, need, _clockOrDay(slot.start, a.plannedStart)]);
    case Decision.noGo:
      final top = [
        for (final e in a.breachTime.take(2)) inSentence(e.key.label),
      ];
      final longest = a.longestSafeStretch;
      final what = top.isEmpty ? tr('the weather') : inSentence(_joinAnd(top));
      final stays = top.length == 2 ? tr('stay') : tr('stays');
      if (longest == Duration.zero) {
        return trf('No safe {0} stretch: {1} {2} outside the limits the whole time.', [need, what, stays]);
      }
      return trf('The longest safe stretch is {0}, but the task needs {1}. {2} {3} outside the limits the rest of the time.', [formatDuration(longest), need, _joinAnd([what]), stays]);
  }
}

String _joinAnd(List<String> parts) {
  final text = parts.length < 2
      ? parts.join()
      : trf('{0} and {1}', [parts.first, parts.last]);
  return text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);
}

/// One short line for a day in the manager's week view.
String dayReason(Assessment a) {
  if (a.nearbyWeatherBlocked) return tr('Nearby weather blocks every slot');
  final buffer = a.buffer;
  if (buffer != null) return bufferShort(buffer);
  switch (a.decision) {
    case Decision.go:
      final end = a.windowEndBreach;
      return end == null
          ? tr('All limits hold')
          : trf('Until {0}, then {1} {2}', [formatClock(end.time), inSentence(end.breaches.first.rule.label), breakWord(end.breaches.first.rule)]);
    case Decision.delay:
      final step = a.plannedBreach;
      if (step == null) return tr('Later start');
      final rule = step.breaches.first.rule;
      return trf('{0} {1} at {2}', [rule.label, breakWord(rule), formatClock(step.time)]);
    case Decision.noGo:
      final top = a.breachTime;
      return top.isEmpty
          ? tr('No suitable window')
          : brokenLimitText(top.first.key);
  }
}
