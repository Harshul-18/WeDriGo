import 'dart:convert';

import 'package:flutter/material.dart' show TimeOfDay;
import 'package:http/http.dart' as http;

import '../core/format.dart';
import 'groq_explanation.dart';
import '../core/rules.dart';

/// Choices the Check form offers, so the AI can only pick one of them.
const Map<Role, List<int>> periodChoices = {
  Role.technician: [24, 48],
  Role.manager: [24, 72, 168],
};
const List<int> climbDownChoices = [10, 20, 30];

/// Form fields filled from a sentence. A null field leaves the form as it is.
class FormDraft {
  final Role? role;
  final String? siteId;
  final String? taskId;
  final DateTime? date;
  final TimeOfDay? start;
  final TimeOfDay? end;
  final int? periodHours;
  final int? climbDownMinutes;

  /// What the user should check: fields the AI could not fill or that the
  /// app changed or dropped.
  final List<String> notes;

  const FormDraft({
    this.role,
    this.siteId,
    this.taskId,
    this.date,
    this.start,
    this.end,
    this.periodHours,
    this.climbDownMinutes,
    this.notes = const [],
  });

  FormDraft withNotes(List<String> extra) => FormDraft(
    role: role,
    siteId: siteId,
    taskId: taskId,
    date: date,
    start: start,
    end: end,
    periodHours: periodHours,
    climbDownMinutes: climbDownMinutes,
    notes: [...notes, ...extra],
  );

  bool get isEmpty =>
      role == null &&
      siteId == null &&
      taskId == null &&
      date == null &&
      start == null &&
      end == null &&
      periodHours == null &&
      climbDownMinutes == null;
}

String _ymd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

/// The system prompt: allowed values, a small calendar, and worked examples
/// built from the loaded sites and tasks, so they stay valid when the CSV
/// files change.
String formSystemPrompt(RuleSet rules, DateTime today) {
  final day = DateTime.utc(today.year, today.month, today.day);
  final calendar = [
    for (var i = 0; i < 8; i++)
      '${_ymd(day.add(Duration(days: i)))} ${_weekdays[day.add(Duration(days: i)).weekday - 1]}'
          '${i == 0
              ? ' (today)'
              : i == 1
              ? ' (tomorrow)'
              : ''}',
  ];
  final sites = rules.sites.values.toList();
  final tasks = rules.tasks.values.toList();
  final techTask = tasks.firstWhere((t) => t.role == Role.technician, orElse: () => tasks.first);
  final managerTask = tasks.firstWhere((t) => t.role == Role.manager, orElse: () => tasks.last);
  final site1 = sites.first;
  final site2 = sites.length > 1 ? sites[1] : sites.first;
  final tomorrow = _ymd(day.add(const Duration(days: 1)));

  String example(String input, Map<String, Object?> output) =>
      'Input: $input\nOutput: ${jsonEncode(output)}';

  return '''
You fill in a wind-farm weather-check form from what the user writes, in any language.
Reply with one JSON object only, no other text, with exactly these keys:
{"role": "technician" | "manager" | null,
 "site": one site id below | null,
 "task": one task id below | null,
 "date": "YYYY-MM-DD" | null,
 "start": "HH:MM" (24-hour) | null,
 "end": "HH:MM" (24-hour, end of the working period) | null,
 "period_hours": 24 | 48 | 72 | 168 | null (how far ahead to look),
 "climb_down_minutes": number | null (time the technician needs to get down or to safety),
 "unclear": [short notes on anything you could not map]}
Use null for anything the user did not say. Never guess a site or task that was not mentioned.
Write times as the user gave them; the form treats them as UTC.
"this week" or "the next days" means period_hours 168; "next two days" means 48.

Sites (id: name):
${[for (final s in sites) '${s.id}: ${s.label}'].join('\n')}

Tasks (id: name, role):
${[for (final t in tasks) '${t.id}: ${t.label}, ${t.role.name}'].join('\n')}

Calendar:
${calendar.join('\n')}

Examples:
${example('${techTask.label.toLowerCase()} at ${site1.label} tomorrow from 7:30, we need 10 minutes to climb down', {'role': techTask.role.name, 'site': site1.id, 'task': techTask.id, 'date': tomorrow, 'start': '07:30', 'end': null, 'period_hours': null, 'climb_down_minutes': 10, 'unclear': <String>[]})}

${example('I am the site manager. Which days this week suit ${managerTask.label.toLowerCase()} at ${site2.label}? Shift 6 to 18.', {'role': 'manager', 'site': site2.id, 'task': managerTask.id, 'date': null, 'start': '06:00', 'end': '18:00', 'period_hours': 168, 'climb_down_minutes': null, 'unclear': <String>[]})}

${example('can we work on turbine 7 on ${_weekdays[day.add(const Duration(days: 3)).weekday - 1]} afternoon?', {
    'role': null,
    'site': null,
    'task': null,
    'date': _ymd(day.add(const Duration(days: 3))),
    'start': '13:00',
    'end': null,
    'period_hours': null,
    'climb_down_minutes': null,
    'unclear': ['turbine 7 is not a listed site', 'no task given'],
  })}''';
}

TimeOfDay? _time(Object? value) {
  if (value is! String) return null;
  final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(value.trim());
  if (m == null) return null;
  final h = int.parse(m.group(1)!);
  final min = int.parse(m.group(2)!);
  if (h > 23 || min > 59) return null;
  return TimeOfDay(hour: h, minute: min);
}

/// Checks the model's reply against the loaded sites, tasks and form choices.
/// Anything unknown is dropped with a note, so the form only ever holds
/// values it could hold from the dropdowns and pickers.
FormDraft parseFormReply(String reply, RuleSet rules) {
  final from = reply.indexOf('{');
  final to = reply.lastIndexOf('}');
  if (from < 0 || to <= from) {
    throw const FormatException('The AI reply had no form data.');
  }
  final json = jsonDecode(reply.substring(from, to + 1));
  if (json is! Map<String, dynamic>) {
    throw const FormatException('The AI reply had no form data.');
  }

  final notes = <String>[
    for (final n in (json['unclear'] is List ? json['unclear'] as List : const []))
      if (n is String && n.trim().isNotEmpty) n.trim(),
  ];

  String? siteId = json['site'] as String?;
  if (siteId != null && !rules.sites.containsKey(siteId)) {
    notes.add('Unknown site "$siteId"; pick it in the form.');
    siteId = null;
  }

  String? taskId = json['task'] as String?;
  if (taskId != null && !rules.tasks.containsKey(taskId)) {
    notes.add('Unknown task "$taskId"; pick it in the form.');
    taskId = null;
  }

  Role? role;
  final roleText = json['role'];
  if (roleText is String) {
    try {
      role = Role.parse(roleText);
    } on FormatException {
      role = null;
    }
  }
  // The task list is filtered by role, so the task decides the role.
  if (taskId != null) role = rules.tasks[taskId]!.role;

  DateTime? date;
  final dateText = json['date'];
  if (dateText is String) {
    final parsed = DateTime.tryParse(dateText.trim());
    if (parsed == null) {
      notes.add('Could not read the date "$dateText".');
    } else {
      date = DateTime.utc(parsed.year, parsed.month, parsed.day);
      final site = rules.sites[siteId];
      if (site != null && site.clampDay(date) != date) {
        notes.add(
          '${formatDay(date)} ${date.year} is outside the forecast data for ${site.label}; '
          'the date was left as it was.',
        );
        date = null;
      }
    }
  }

  final start = _time(json['start']);
  final end = _time(json['end']);
  if (json['start'] != null && start == null) {
    notes.add('Could not read the start time.');
  }
  if (json['end'] != null && end == null) notes.add('Could not read the end time.');

  int? period;
  final periodValue = json['period_hours'];
  if (periodValue is num) {
    final allowed = periodChoices[role ?? Role.manager]!;
    if (allowed.contains(periodValue.toInt())) {
      period = periodValue.toInt();
    } else {
      notes.add(
        '${periodValue.toInt()} h ahead is not an option here; pick the period in the form.',
      );
    }
  }

  int? climbDown;
  final climbValue = json['climb_down_minutes'];
  if (climbValue is num && climbValue > 0) {
    // Round up, never down: more time to get down is the safe side.
    climbDown = climbDownChoices.firstWhere(
      (c) => c >= climbValue,
      orElse: () => climbDownChoices.last,
    );
    if (climbValue > climbDownChoices.last) {
      notes.add(
        'You need ${climbValue.toInt()} min to get down, but the longest option is '
        '${climbDownChoices.last} min. Plan the extra time yourself.',
      );
    } else if (climbDown != climbValue) {
      notes.add('Time to get down rounded up from ${climbValue.toInt()} to $climbDown min.');
    }
  }

  return FormDraft(
    role: role,
    siteId: siteId,
    taskId: taskId,
    date: date,
    start: start,
    end: end,
    periodHours: period,
    climbDownMinutes: climbDown,
    notes: notes,
  );
}

/// Turns a sentence into form fields with the language model. The model only
/// fills the form: the user reviews it and the rule engine makes the decision.
Future<FormDraft> formFromText(
  String text, {
  required RuleSet rules,
  DateTime? today,
  http.Client? client,
  String? apiKey,
  String? proxyUrl,
}) async {
  final reply = await groqChat(
    system: formSystemPrompt(rules, today ?? DateTime.now().toUtc()),
    user: 'Input: ${text.trim()}\nOutput:',
    client: client,
    apiKey: apiKey,
    proxyUrl: proxyUrl,
    timeout: const Duration(seconds: 12),
    maxTokens: 500,
  );
  return parseFormReply(reply, rules);
}
