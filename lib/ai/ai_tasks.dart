// What the on-device model is used for. Each task checks the model's JSON
// before using it and falls back to the rule-based version.

import '../core/config.dart';
import '../core/format.dart';
import '../core/rules.dart';
import 'interfaces.dart';
import 'on_device_ai.dart';
import 'prompts.dart';

// ----------------------------------------------------------------- Checking

String? siteOrNull(Object? v, RuleSet rules) => v is String && rules.sites.containsKey(v) ? v : null;

String? taskOrNull(Object? v, Set<String> allowed) => v is String && allowed.contains(v) ? v : null;

/// "2025-03-16" → that day (UTC), or null.
DateTime? dayOrNull(Object? v) {
  if (v is! String) return null;
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(v.trim());
  if (m == null) return null;
  final d = DateTime.utc(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  return d.month == int.parse(m[2]!) ? d : null; // rejects 2025-02-31
}

/// "09:05" → 540 (rounded to 10 minutes), only inside working hours.
int? startOrNull(Object? v) {
  if (v is! String) return null;
  final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(v.trim());
  if (m == null) return null;
  final h = int.parse(m[1]!), min = int.parse(m[2]!);
  if (h > 23 || min > 59) return null;
  final rounded = ((h * 60 + min + 5) ~/ 10) * 10;
  return rounded >= workStartMinutes && rounded < workEndMinutes ? rounded : null;
}

String siteList(RuleSet rules) => [for (final s in rules.sites.values) '${s.id} (${s.label})'].join(', ');

String taskList(Iterable<TaskRule> tasks) =>
    [for (final t in tasks) '${t.id} (${t.label}, ${t.window == null ? 'whole working period' : formatDuration(t.window!)})'].join(', ');

String isoDay(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} (${formatWeekday(d)})';

// --------------------------------------------------------------- Describe it

/// Describe it with Gemma: JSON form fields, checked, gaps filled by the rules.
/// Falls back to [RuleFormFiller] when the model is missing or fails.
class GemmaFormFiller {
  final OnDeviceAi ai;

  const GemmaFormFiller(this.ai);

  Future<FormGuess> fill(String text, {required RuleSet rules, required DateTime today, required Role role}) async {
    final rule = const RuleFormFiller().fill(text, rules: rules, today: today, role: role);
    if (!ai.available) return rule;
    final allowed = [for (final t in rules.tasks.values) if (role == Role.manager || t.role == role) t];
    final ids = {for (final t in allowed) t.id};
    final guess = await ai.json('form', formPrompt(
      text: text,
      sites: siteList(rules),
      tasks: taskList(allowed),
      today: isoDay(today),
      workingHours: workingHoursText,
    ), (j) {
      if (!j.containsKey('site_id') && !j.containsKey('task_id')) return null;
      final g = FormGuess(
        siteId: siteOrNull(j['site_id'], rules),
        taskId: taskOrNull(j['task_id'], ids),
        day: dayOrNull(j['date']),
        startMinutes: startOrNull(j['start_utc']),
      );
      final empty = g.siteId == null && g.taskId == null && g.day == null && g.startMinutes == null;
      return empty ? null : g;
    });
    if (guess == null) return rule;
    return FormGuess(
      siteId: guess.siteId ?? rule.siteId,
      taskId: guess.taskId ?? rule.taskId,
      day: guess.day ?? rule.day,
      startMinutes: guess.startMinutes ?? rule.startMinutes,
    );
  }
}

// --------------------------------------------------------------- Week jobs

/// One job understood from "Blade replacement at Natenstedt, two tower ...".
class JobGuess {
  final String taskId;
  final String siteId;
  final int count;
  final DateTime? earliest;
  final DateTime? deadline;

  const JobGuess(this.taskId, this.siteId, this.count, {this.earliest, this.deadline});
}

const Map<String, int> _numbers = {'one': 1, 'a': 1, 'an': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5};

/// Rule-based: splits at commas and "and", then reads each part like
/// Describe it. A part without a site takes the previous part's site.
List<JobGuess> ruleJobsFromText(String text, RuleSet rules, DateTime today) {
  final guesses = <JobGuess>[];
  String? lastSite;
  for (final part in text.toLowerCase().split(RegExp(r',|;|\band\b|\bplus\b'))) {
    final g = const RuleFormFiller().fill(part, rules: rules, today: today, role: Role.manager);
    final site = g.siteId ?? lastSite;
    lastSite = site;
    if (g.taskId == null || site == null || g.taskId == siteAccessTaskId) continue;
    var count = 1;
    for (final w in part.split(RegExp(r'\s+'))) {
      final n = _numbers[w] ?? int.tryParse(w);
      if (n != null && n >= 1 && n <= 5) {
        count = n;
        break;
      }
    }
    guesses.add(JobGuess(g.taskId!, site, count));
  }
  return guesses;
}

/// With Gemma when available, else (or when its answer fails the checks)
/// the rule-based reader.
Future<List<JobGuess>> jobsFromText(String text, RuleSet rules, DateTime today, OnDeviceAi ai) async {
  if (ai.available) {
    final tasks = [for (final t in rules.tasks.values) if (t.id != siteAccessTaskId) t];
    final ids = {for (final t in tasks) t.id};
    final jobs = await ai.json('jobs', jobsPrompt(text: text, sites: siteList(rules), tasks: taskList(tasks), today: isoDay(today)), (j) {
      final list = j['jobs'];
      if (list is! List) return null;
      final out = <JobGuess>[];
      for (final raw in list) {
        if (raw is! Map) continue;
        final task = taskOrNull(raw['task_id'], ids), site = siteOrNull(raw['site_id'], rules);
        if (task == null || site == null) continue; // unknown task or site: dropped
        final count = raw['count'] is num ? (raw['count'] as num).round().clamp(1, 5) : 1;
        out.add(JobGuess(task, site, count, earliest: dayOrNull(raw['earliest']), deadline: dayOrNull(raw['deadline'])));
      }
      return out.isEmpty ? null : out;
    });
    if (jobs != null) return jobs;
  }
  return ruleJobsFromText(text, rules, today);
}

// ------------------------------------------------------------------ Intents

/// "Don't start", "not yet": never read a keyword in a negated phrase.
bool _negated(String text) => hasKeyword(text, const ['not', "don't", 'dont', 'no', 'wait', 'later']);

enum StartIntent { start, cancel, other }

/// Keywords first; only unmatched speech goes to the model. Unclear is never "start".
Future<StartIntent> classifyStart(String text, OnDeviceAi ai) async {
  if (hasKeyword(text, cancelWords)) return StartIntent.cancel;
  if (_negated(text)) return StartIntent.other;
  if (hasKeyword(text, startWords)) return StartIntent.start;
  final intent = await ai.json('start', startIntentPrompt(text), (j) => switch (j['intent']) {
        'start' => StartIntent.start,
        'cancel' => StartIntent.cancel,
        'other' => StartIntent.other,
        _ => null,
      });
  return intent ?? StartIntent.other;
}

enum AlarmIntent { confirm, moreTime, problem, unclear }

class AlarmReply {
  final AlarmIntent intent;
  final int? minutes;

  const AlarmReply(this.intent, [this.minutes]);
}

/// Problem words win over everything: escalation is never delayed.
Future<AlarmReply> classifyAlarm(String text, OnDeviceAi ai) async {
  if (hasKeyword(text.toLowerCase().replaceAll('no problem', ''), problemWords)) {
    return const AlarmReply(AlarmIntent.problem);
  }
  if (!_negated(text) && hasKeyword(text, confirmWords)) return const AlarmReply(AlarmIntent.confirm);
  final reply = await ai.json('alarm', alarmIntentPrompt(text), (j) {
    final minutes = j['minutes'] is num ? (j['minutes'] as num).round() : null;
    return switch (j['intent']) {
      'confirm' => const AlarmReply(AlarmIntent.confirm),
      'problem' => const AlarmReply(AlarmIntent.problem),
      'more_time' => AlarmReply(AlarmIntent.moreTime, minutes != null && minutes > 0 && minutes <= 120 ? minutes : null),
      'unclear' => const AlarmReply(AlarmIntent.unclear),
      _ => null,
    };
  });
  return reply ?? const AlarmReply(AlarmIntent.unclear);
}
