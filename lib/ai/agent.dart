// The assistant tab's agent: a chat that can call WeDriGo's own tools.
//
// How one turn works (tool calling on Groq or the KIT KI-Toolbox):
// 1. The model gets one system message (chat_prompts.dart), the whole chat
//    so far as user / assistant / tool messages, and the tool definitions.
// 2. It answers with text, or with tool calls. Tools that only read run at
//    once and their result goes back as a tool message; then the model is
//    called again. This repeats until it answers with text (at most
//    [chatMaxSteps] calls).
// 3. Tools that change something wait for the user's Confirm. The outcome
//    goes back to the model as the tool result and it continues.
// 4. Go / Delay / No-Go always come from the engine: its text is shown as a
//    card under the model's answer.
//
// Photos still use the older one-shot JSON flow (the vision model has no
// tool calling). Without AI, keyword rules pick the tool instead.
// Every request and response is kept in [AssistantAgent.log] for the
// AI inspector screen.

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/config.dart';
import '../core/engine.dart' show Assessment, checkTask;
import '../core/explain.dart';
import '../core/format.dart';
import '../core/rules.dart';
import '../core/weather.dart' show loadForecast;
import '../data/control_room.dart';
import '../data/repositories.dart' show AssignedJob;
import '../state/app_state.dart';
import 'ai_tasks.dart';
import 'chat_prompts.dart';
import 'chat_backend.dart';
import 'interfaces.dart';
import 'prompts.dart' show hasKeyword, problemWords;

/// What a tool hands back: the text to show, and what to open with it.
class ToolResult {
  final String text;

  /// A check the user can open (and start the task from).
  final CheckResult? check;

  /// 'schedule' or 'jobs': a manager screen to open.
  final String? open;

  /// Extra facts for the model only (not shown in the chat).
  final Map<String, Object?> data;

  /// False for background information (forecast, limits): no card in the chat.
  final bool show;

  const ToolResult(this.text, {this.check, this.open, this.data = const {}, this.show = true});

  /// The tool message content the model gets.
  String forModel() => jsonEncode({'result': text, ...data});
}

class AgentTool {
  final String name;

  /// True when it changes something: the user confirms first.
  final bool confirm;

  /// Checks the arguments. Returns a question for the user when something
  /// is missing, or null when [run] can go ahead.
  final String? Function(Map<String, dynamic> args) missing;

  final Future<ToolResult> Function(Map<String, dynamic> args) run;

  const AgentTool(this.name, {this.confirm = false, required this.missing, required this.run});
}

/// A step waiting for "Confirm".
class PendingAction {
  final AgentTool tool;
  final Map<String, dynamic> args;

  /// "Draft job: Blade delamination repair at Schonwohld".
  final String summary;

  /// The model's tool call this answers; null for a keyword-rule action.
  final String? toolCallId;

  /// null while waiting; true confirmed; false cancelled.
  bool? confirmed;

  PendingAction(this.tool, this.args, this.summary, {this.toolCallId});
}

class ChatMessage {
  final bool fromUser;
  String text;
  final Uint8List? image;

  /// "AI: check_weather", "check_weather → engine" lines, shown small under the answer.
  final List<String> trace = [];

  PendingAction? action;

  /// Engine answers shown as cards under the text.
  final List<ToolResult> results = [];

  /// The last engine answer, if any.
  ToolResult? get result => results.lastOrNull;

  /// True when the text came from the model (shown as an AI suggestion).
  bool aiText = false;

  ChatMessage.user(this.text, {this.image}) : fromUser = true;
  ChatMessage.assistant(this.text) : fromUser = false, image = null;
}

class AssistantAgent extends ChangeNotifier {
  final AppState app;

  AssistantAgent(this.app);

  /// What the chat shows.
  final List<ChatMessage> messages = [];

  /// What the model has seen: user, assistant (with tool calls) and tool
  /// messages. The system message is built fresh for every call.
  final List<Map<String, dynamic>> conversation = [];

  /// Every request and response, for the AI inspector.
  final AiLog log = AiLog();

  bool busy = false;

  /// More actions from the same model answer, waiting for their own Confirm
  /// card after the open one is answered: (tool, arguments, tool call id).
  final List<(AgentTool, Map<String, dynamic>, String)> _queuedConfirms = [];

  /// Which provider and model the chat uses (switch in the AI inspector).
  final ChatBackend backend = ChatBackend();

  /// True when the chat runs on a model with tool calling (Groq or KIT).
  bool get usesTools => app.ai.enabled && backend.ready;

  void clear() {
    messages.clear();
    conversation.clear();
    _queuedConfirms.clear();
    notifyListeners();
  }

  bool get _manager => app.role == Role.manager;

  // ----------------------------------------------------------------- Tools

  Map<String, AgentTool> get tools =>
      {for (final t in [..._sharedTools, ...(_manager ? _managerTools : _technicianTools)]) t.name: t};

  /// Read-only tools for both roles.
  late final List<AgentTool> _sharedTools = [
    AgentTool(
      'check_weather',
      missing: (a) => _site(a) == null
          ? 'Which site?'
          : _task(a) == null
              ? 'Which task?'
              : null,
      run: _checkWeather,
    ),
    AgentTool(
      'find_best_days',
      missing: (a) => _site(a) == null
          ? 'Which site?'
          : _task(a) == null
              ? 'Which task?'
              : null,
      run: _findBestDays,
    ),
    AgentTool('get_forecast', missing: (a) => _site(a) == null ? 'Which site?' : null, run: _getForecast),
    AgentTool('get_task_limits', missing: (_) => null, run: (a) async => _getTaskLimits(a)),
  ];

  late final List<AgentTool> _technicianTools = [
    AgentTool('task_status', missing: (_) => null, run: (_) => _taskStatus()),
    AgentTool('my_jobs', missing: (_) => null, run: (_) async => _myJobs()),
    AgentTool(
      'report_damage',
      confirm: true,
      missing: (a) => _text(a['damage']) == null ? 'What damage do you see?' : null,
      run: _reportDamage,
    ),
    AgentTool('call_for_help', confirm: true, missing: (_) => null, run: _callForHelp),
  ];

  late final List<AgentTool> _managerTools = [
    AgentTool('technician_status', missing: (_) => null, run: (_) async => _technicianStatus()),
    AgentTool('list_jobs', missing: (_) => null, run: (a) async => _listJobs(a)),
    AgentTool('people_status', missing: (_) => null, run: (a) async => _peopleStatus(a)),
    AgentTool(
      'schedule_job',
      confirm: true,
      missing: (a) => _task(a) == null
          ? 'Which task?'
          : _site(a) == null
              ? 'Which site?'
              : dayOrNull(a['date']) == null
                  ? 'Which day?'
                  : _badPeople(a['people']),
      run: _scheduleJob,
    ),
    AgentTool(
      'unassign_job',
      confirm: true,
      missing: (a) => _job(a['job_id']) == null ? 'Which job? (job_id from list_jobs)' : null,
      run: _unassignJob,
    ),
  ];

  // ------------------------------------------------------- Argument checks

  /// Tasks this role may check and book.
  List<TaskRule> get _allowedTasks =>
      [for (final t in app.rules.tasks.values) if (_manager || t.role == Role.technician) t];

  String? _site(Map<String, dynamic> a) => siteOrNull(a['site_id'], app.rules);

  String? _task(Map<String, dynamic> a) => taskOrNull(a['task_id'], {for (final t in _allowedTasks) t.id});

  /// True when [text] names a site (its first 4 letters are enough).
  bool _namesSite(String text) =>
      app.rules.sites.values.any((s) => text.toLowerCase().contains(s.label.toLowerCase().substring(0, 4)));

  String? _text(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;

  /// An assigned job by id (any member of a team).
  AssignedJob? _job(Object? id) => app.assigned.where((j) => j.id == id).firstOrNull;

  /// Technician names the model gave, matched to the app's people (first
  /// names are enough). Null when none were given.
  List<String>? _people(Object? v) {
    if (v is! List || v.isEmpty) return null;
    final out = <String>[];
    for (final raw in v) {
      final s = '$raw'.trim().toLowerCase();
      final match = app.assignablePeople
          .where((p) => p.toLowerCase() == s || p.toLowerCase().split(' ').first == s.split(' ').first)
          .firstOrNull;
      if (match == null) return const [];
      if (!out.contains(match)) out.add(match);
    }
    return out;
  }

  String? _badPeople(Object? v) {
    final p = _people(v);
    if (p == null) return null; // the app picks two free technicians
    if (p.isEmpty) return 'Who? Technicians: ${app.assignablePeople.join(', ')}.';
    if (p.length < 2) return 'Jobs need two technicians. Who goes with ${p.first}?';
    return null;
  }


  /// "HH:MM" → minutes of the day (any hour), or null.
  int? _clockOrNull(Object? v) {
    if (v is! String) return null;
    final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(v.trim());
    if (m == null) return null;
    final h = int.parse(m[1]!), min = int.parse(m[2]!);
    return h > 24 || min > 59 ? null : (h * 60 + min).clamp(0, 24 * 60);
  }

  // --------------------------------------------------------- Shared tools

  Future<ToolResult> _checkWeather(Map<String, dynamic> a) async {
    final site = app.siteById(_site(a)!);
    final task = app.rules.tasks[_task(a)]!;
    final asked = dayOrNull(a['date']) ?? app.clock.today;
    final day = site.clampDay(asked);
    final start = startOrNull(a['start_time']) ?? workStartMinutes;
    final r = await app.runCheck(site: site, task: task, day: day, startMinutes: start);
    final x = r.assessment;
    final slot = x.workSlot;
    final head = slot == null
        ? 'NO-GO for ${task.label} at ${site.label}, ${formatDate(day)}: no safe window '
            '${start == workStartMinutes ? 'in working hours' : 'from ${formatMinutes(start)} to the end of working hours'}.'
        : '${x.decision.label.toUpperCase()} for ${task.label} at ${site.label}, ${formatDate(day)}: '
            '${formatSlot(slot.start, slot.end)}. Be down by ${formatClock(slot.end)}.';
    return ToolResult(
      '${_movedNote(site, asked, day)}$head\n${whyText(x)}',
      check: r,
      data: {
        'checked_from': formatMinutes(start),
        'note': start == workStartMinutes
            ? 'Checked from the start of working hours.'
            : 'Checked only from ${formatMinutes(start)} on. Earlier times that day were not checked.',
        'engine_facts': _facts(x, slot?.end),
        'forecast_source': r.snapshot.sourceLabel,
      },
    );
  }

  Future<ToolResult> _findBestDays(Map<String, dynamic> a) async {
    final site = app.siteById(_site(a)!);
    final task = app.rules.tasks[_task(a)]!;
    final asked = dayOrNull(a['from_date']) ?? app.clock.today;
    final from = site.clampDay(asked);
    final week = await app.checkDays(site, task, from, lookAheadOptions.last);
    final lines = [
      for (final d in week.days)
        '• ${formatDate(d.day)}: ${d.assessment == null ? 'no forecast' : d.assessment!.workSlot == null ? 'No-Go' : '${d.assessment!.decision.label} ${formatSlot(d.assessment!.workSlot!.start, d.assessment!.workSlot!.end)}'}',
    ];
    final best = week.bestDay;
    return ToolResult('${_movedNote(site, asked, from)}${task.label} at ${site.label}:\n${lines.join('\n')}\n'
        '${best == null ? 'No safe day in these 5 days.' : 'Best: ${formatDate(best.day)}.'}');
  }

  /// Hourly values for one site and day (information only).
  Future<ToolResult> _getForecast(Map<String, dynamic> a) async {
    final site = app.siteById(_site(a)!);
    final asked = dayOrNull(a['date']) ?? app.clock.today;
    final day = site.clampDay(asked);
    final fromMin = _clockOrNull(a['from_time']) ?? workStartMinutes;
    final toMin = _clockOrNull(a['to_time']) ?? workEndMinutes;
    final from = siteTimeToUtc(day, fromMin), to = siteTimeToUtc(day, toMin < fromMin ? fromMin : toMin);
    final snapshot = await loadForecast(site: site, from: from, to: to, variables: app.rules.variables, cache: app.cache);
    final units = <String, String>{
      for (final t in app.rules.tasks.values)
        for (final l in t.limits) l.variable: l.unit,
    };
    final rows = [for (final r in snapshot.rows) if (!r.time.isBefore(from) && !r.time.isAfter(to)) r];
    // One row per hour is enough for the model (the data has 10-minute steps).
    final hourly = rows.where((r) => r.time.minute == 0).toList();
    final shown = hourly.isEmpty ? rows : hourly;
    final variables = {for (final r in shown) ...r.values.keys};
    return ToolResult(
      '${_movedNote(site, asked, day)}Forecast for ${site.label}, ${formatDate(day)}, '
      '${formatMinutes(fromMin)}–${formatMinutes(toMin)}: ${shown.length} rows.',
      show: false,
      data: {
        'site': site.label,
        'date': isoDay(day),
        'forecast_source': snapshot.sourceLabel,
        'variables': {
          for (final v in variables) v: '${variableLabels[v] ?? v}${(units[v] ?? '').isEmpty ? '' : ' (${units[v]})'}',
        },
        'rows': [
          for (final r in shown)
            {
              'time': formatClock(r.time),
              for (final e in r.values.entries) e.key: double.parse(e.value.toStringAsFixed(1)),
            },
        ],
      },
    );
  }

  ToolResult _getTaskLimits(Map<String, dynamic> a) {
    final one = taskOrNull(a['task_id'], app.rules.tasks.keys.toSet());
    final tasks = one == null ? app.rules.tasks.values.toList() : [app.rules.tasks[one]!];
    return ToolResult(
      one == null ? 'Weather limits for all ${tasks.length} tasks.' : 'Weather limits for ${tasks.first.label}.',
      show: false,
      data: {
        'tasks': [
          for (final t in tasks)
            {
              'task_id': t.id,
              'name': t.label,
              'done_by': t.role.label,
              'needs_continuous_safe_window': t.window == null ? 'the whole working period' : formatDuration(t.window!),
              'limits': [for (final l in t.limits) '${l.label} ${l.limitText}'],
            },
        ],
        'notes_from_the_rules_file': app.rules.notes,
      },
    );
  }

  // ----------------------------------------------------- Technician tools

  Future<ToolResult> _taskStatus() async {
    final c = app.myActive;
    if (c == null) return const ToolResult('No task in progress.');
    final left = c.phoneDownBy.difference(app.clock.now);
    final text = '${c.taskLabel} at ${c.siteLabel}. Be down by ${formatClock(c.phoneDownBy)} '
        '(${left.isNegative ? 'overdue' : '${formatDuration(left)} left'}). '
        'Climb-down alarm at ${formatClock(c.climbDownAt)}.';
    final data = <String, Object?>{
      'now': formatDayTime(app.clock.now),
      'work_slot': formatSlot(c.workStart, c.workEnd),
      'be_down_by': formatDayTime(c.phoneDownBy),
      'climb_down_alarm': formatDayTime(c.climbDownAt),
      'time_to_get_down': formatDuration(c.descent),
      if (c.alertText != null) 'alert_on_phone': c.alertText,
    };
    // The engine's reasons for this task, from the current forecast.
    final task = app.rules.tasks[c.taskId];
    if (task != null) {
      try {
        final site = app.siteById(c.siteId);
        final end = siteTimeToUtc(siteDay(c.workStart), workEndMinutes);
        final snapshot = await loadForecast(
          site: site,
          from: c.workStart.subtract(const Duration(hours: 4)),
          to: end,
          variables: app.rules.variables,
          cache: app.cache,
        );
        final x = checkTask(
          rows: snapshot.rows,
          task: task,
          site: site,
          plannedStart: c.workStart,
          required: c.workEnd.difference(c.workStart),
          periodEnd: end,
        );
        data['engine_facts'] = _facts(x, c.phoneDownBy);
        data['note'] = 'engine_facts are the engine\'s check of this task with the current forecast. '
            '"Be down by" above is the time the alarm uses.';
      } on Object catch (e) {
        data['engine_facts_error'] = 'No forecast for this task right now ($e).';
      }
    }
    return ToolResult(text, data: data);
  }

  ToolResult _myJobs() {
    final jobs = app.myJobs;
    if (jobs.isEmpty) return const ToolResult('No jobs assigned to your crew.');
    return ToolResult([
      for (final j in jobs) '• ${j.taskLabel} at ${j.siteLabel}, ${formatDate(j.start)} ${formatSlot(j.start, j.end)}',
    ].join('\n'));
  }

  /// Damage reports from this chat, newest last (demo: kept on this phone).
  final List<String> damageReports = [];

  Future<ToolResult> _reportDamage(Map<String, dynamic> a) async {
    final siteId = _site(a) ?? app.myActive?.siteId ?? app.form.siteId;
    final site = app.siteById(siteId);
    final taskId = _task(a) ?? taskOrNull(a['task_id'], app.rules.tasks.keys.toSet());
    final severity = const {'low', 'medium', 'high'}.contains(a['severity']) ? a['severity'] as String : 'unknown';
    final repair = taskId == null ? '' : ' Suggested repair: ${app.rules.tasks[taskId]!.label}.';
    final text = '${_text(a['component']) ?? 'Turbine'}: ${_text(a['damage'])} (severity $severity) at ${site.label}.$repair';
    damageReports.add(text);
    return ToolResult('Report saved for ${_managerName()}: $text\n'
        'Demo: it is kept on this phone; your site manager plans the repair.');
  }

  Future<ToolResult> _callForHelp(Map<String, dynamic> a) async {
    final reason = _text(a['reason']) ?? 'Help requested from the assistant';
    final phone = app.profile?.managerPhone ?? '';
    return ToolResult('${_managerName()} has been alerted (simulated): "$reason".'
        '${phone.isEmpty ? '' : ' If you can, call $phone.'}');
  }

  String _managerName() {
    final n = app.profile?.managerName ?? '';
    return n.isEmpty ? 'your site manager' : n;
  }

  /// The engine's facts for the model, with "be down by" as the app shows it.
  /// The engine's own `must_be_down_by` is when conditions break (or work
  /// plus descent ends), which can be later than the app's "be down by"
  /// (the end of the work slot), so it is renamed to avoid two different
  /// "be down by" times.
  Map<String, Object?> _facts(Assessment x, DateTime? beDownBy) {
    // Times are the app's local times; the "_utc" in the engine's key names is dropped.
    final f = {for (final e in assessmentFacts(x).entries) e.key.replaceAll('_utc', ''): e.value};
    final breaks = f.remove('must_be_down_by');
    if (breaks != null) f['conditions_hold_until'] = breaks;
    if (beDownBy != null) f['be_down_by'] = formatDayTime(beDownBy);
    return f;
  }

  /// Said first when the site's forecast does not cover the day asked for.
  String _movedNote(Site site, DateTime asked, DateTime used) => asked == used
      ? ''
      : 'The ${site.label} forecast does not cover ${formatDate(asked)}, so this is for ${formatDate(used)}.\n';

  // -------------------------------------------------------- Manager tools

  /// Who is on a turbine now, and who needs attention.
  ToolResult _technicianStatus() {
    final now = app.clock.now;
    final active = app.room.active;
    if (active.isEmpty) return const ToolResult('Nobody is on a turbine right now.');
    String status(CheckIn c) => switch (c.statusAt(now)) {
          TechnicianStatus.ok => 'working',
          TechnicianStatus.climbingDown => 'climbing down',
          TechnicianStatus.noReply => 'NO REPLY to the alert',
          TechnicianStatus.overdue => 'OVERDUE',
          TechnicianStatus.done => 'down',
        };
    return ToolResult([
      for (final c in active)
        '• ${c.technician}: ${c.taskLabel} at ${c.siteLabel}, ${status(c)}, down by ${formatClock(c.mustBeDownBy)}',
    ].join('\n'));
  }

  /// One line per team job: day, slot, task, site, people, job id.
  String _jobLine(List<AssignedJob> team) {
    final j = team.first;
    return '• ${formatDate(siteDay(j.start))} ${formatSlot(j.start, j.end)}: ${j.taskLabel} at ${j.siteLabel}, '
        '${[for (final t in team) t.assignee].join(' and ')} (job_id ${j.id})';
  }

  /// Assigned jobs from [from_date] (default today) for [days] days (default 7).
  ToolResult _listJobs(Map<String, dynamic> a) {
    final from = dayOrNull(a['from_date']) ?? app.clock.today;
    final days = a['days'] is num ? (a['days'] as num).round().clamp(1, 31) : 7;
    final until = from.add(Duration(days: days));
    final seen = <String>{};
    final teams = <List<AssignedJob>>[];
    for (final j in [...app.assigned]..sort((x, y) => x.start.compareTo(y.start))) {
      if (j.start.isBefore(from) || !j.start.isBefore(until)) continue;
      final key = j.teamId ?? j.id;
      if (!seen.add(key)) continue;
      teams.add(app.teamFor(j));
    }
    if (teams.isEmpty) {
      return ToolResult('No jobs from ${formatDate(from)} to ${formatDate(until.subtract(const Duration(days: 1)))}.');
    }
    return ToolResult('Jobs from ${formatDate(from)}:\n${[for (final t in teams) _jobLine(t)].join('\n')}');
  }

  /// Each technician's jobs on [date] (default today), or "free".
  ToolResult _peopleStatus(Map<String, dynamic> a) {
    final day = dayOrNull(a['date']) ?? app.clock.today;
    final lines = [
      for (final p in app.assignablePeople)
        () {
          final jobs = app.jobsOf(p, day);
          return '• $p: ${jobs.isEmpty ? 'free' : jobs.map((j) => '${formatSlot(j.start, j.end)} ${j.taskLabel} at ${j.siteLabel}').join('; ')}';
        }(),
    ];
    return ToolResult('Technicians on ${formatDate(day)}:\n${lines.join('\n')}');
  }

  /// Checks the task that day from the start of working hours and gives the
  /// engine's work slot to two technicians (the named ones, or two free ones).
  Future<ToolResult> _scheduleJob(Map<String, dynamic> a) async {
    final site = app.siteById(_site(a)!);
    final task = app.rules.tasks[_task(a)]!;
    final asked = dayOrNull(a['date'])!;
    final day = site.clampDay(asked);
    final r = await app.runCheck(site: site, task: task, day: day, startMinutes: workStartMinutes);
    final x = r.assessment;
    final slot = x.workSlot;
    if (slot == null) {
      return ToolResult('${_movedNote(site, asked, day)}Not scheduled: NO-GO for ${task.label} at ${site.label}, ${formatDate(day)}. '
          'No safe window that day.\n${whyText(x)}',
          check: r, data: {'engine_facts': _facts(x, null)});
    }
    final people = _people(a['people']) ??
        [for (final p in app.assignablePeople) if (app.busyReason(p, slot) == null) p].take(2).toList();
    if (people.length < 2) {
      return ToolResult('Not scheduled: fewer than two technicians are free ${formatDate(day)} ${formatSlot(slot.start, slot.end)}.',
          check: r);
    }
    try {
      await app.assignTeam(x, people);
    } on Object catch (e) {
      return ToolResult('Not scheduled: $e', check: r);
    }
    return ToolResult(
      '${_movedNote(site, asked, day)}Scheduled ${task.label} at ${site.label}, ${formatDate(day)} '
      '${formatSlot(slot.start, slot.end)} for ${people.join(' and ')} '
      '(${x.decision.label}${x.decision.label == 'Go' ? '' : ' from the start of working hours'}).',
      check: r,
      data: {'engine_facts': _facts(x, slot.end)},
    );
  }

  Future<ToolResult> _unassignJob(Map<String, dynamic> a) async {
    final job = _job(a['job_id'])!;
    final removed = await app.unassignTeam(job.id);
    return ToolResult('Removed ${job.taskLabel} at ${job.siteLabel}, ${formatDate(siteDay(job.start))} '
        '${formatSlot(job.start, job.end)} (${[for (final j in removed) j.assignee].join(' and ')}).');
  }

  // ------------------------------------------------------------- One turn

  /// Handles one user message (text, a photo, or both).
  Future<ChatMessage> send(String text, {Uint8List? image}) async {
    _dropOpenConfirms();
    final user = ChatMessage.user(text.trim(), image: image);
    messages.add(user);
    final reply = ChatMessage.assistant('…');
    messages.add(reply);
    busy = true;
    notifyListeners();
    try {
      await _answer(user, reply);
    } on Object catch (e) {
      reply.text = 'Something went wrong: $e';
    }
    if (reply.text == '…') reply.text = '';
    busy = false;
    notifyListeners();
    return reply;
  }

  Future<void> _answer(ChatMessage user, ChatMessage reply) async {
    // Safety words never wait for the model.
    if (!_manager && hasKeyword(user.text.toLowerCase().replaceAll('no problem', ''), problemWords)) {
      reply.text = 'Do you want me to alert your supervisor now?';
      _propose(reply, tools['call_for_help']!, {'reason': user.text});
      if (usesTools) {
        conversation.add({'role': 'user', 'content': user.text});
        conversation.add({'role': 'assistant', 'content': '${reply.text} (Confirm button shown: ${reply.action!.summary})'});
      }
      return;
    }

    if (user.image != null) return _photoTurn(user, reply);

    if (usesTools) {
      final mark = conversation.length;
      conversation.add({'role': 'user', 'content': user.text});
      try {
        await _runModel(reply);
        return;
      } on Object catch (e) {
        // Back to before this turn, then the keyword rules.
        conversation.removeRange(mark, conversation.length);
        reply
          ..results.clear()
          ..action = null
          ..aiText = false
          ..trace.add('AI failed (${_shortError(e)}) → keyword rules');
      }
    } else {
      reply.trace.add('No AI → keyword rules');
    }
    await _ruleTurn(user, reply);
  }

  /// Calls the model until it answers with text, runs its tool calls, or
  /// stops at a tool that needs Confirm.
  Future<void> _runModel(ChatMessage reply) async {
    for (var step = 1; step <= chatMaxSteps; step++) {
      final message = await chatWithTools(
        backend: backend,
        messages: [
          {'role': 'system', 'content': chatSystemPrompt(promptContext())},
          ...conversation,
        ],
        tools: toolSpecs(),
        log: log,
        label: 'step $step',
      );
      final raw = (message['content'] as String?)?.trim() ?? '';
      final calls = [for (final c in (message['tool_calls'] as List?) ?? const []) (c as Map).cast<String, dynamic>()];
      // Thinking that leaked into the answer is cut off (the inspector keeps the raw reply).
      final answer = calls.isEmpty ? _answerOnly(raw) : raw;
      final content = calls.isEmpty ? _withoutValues(answer) : raw;
      // Kept as sent back to the model: role, content and tool calls (not its reasoning).
      conversation.add({
        'role': 'assistant',
        'content': content,
        if (calls.isNotEmpty) 'tool_calls': calls,
      });

      if (calls.isEmpty) {
        reply.trace.add(step == 1 ? 'AI: reply only' : 'AI: answer');
        if (answer != _plain(raw).trim()) reply.trace.add('thinking text hidden (AI inspector)');
        if (content != answer) reply.trace.add('weather values left out (on the card)');
        reply.text = content.isEmpty ? 'The AI sent an empty answer. See the AI inspector.' : content;
        reply.aiText = true;
        return;
      }
      reply.trace.add('AI: ${[for (final c in calls) (c['function'] as Map)['name']].join(', ')}');
      for (final call in calls) {
        await _runCall(reply, call);
      }
      notifyListeners();
      if (reply.action != null && reply.action!.confirmed == null) {
        reply.text = content.isEmpty ? 'Please confirm or cancel:' : _plain(content);
        reply.aiText = content.isNotEmpty;
        return; // continues in [confirm]
      }
    }
    reply.text = 'I could not finish this in $chatMaxSteps steps. The AI inspector shows what happened.';
  }

  /// Runs one tool call and adds its tool message (or proposes it for Confirm).
  Future<void> _runCall(ChatMessage reply, Map<String, dynamic> call) async {
    final id = call['id'] as String;
    final fn = (call['function'] as Map).cast<String, dynamic>();
    final name = fn['name'] as String? ?? '';
    void answer(Map<String, Object?> content) =>
        conversation.add({'role': 'tool', 'tool_call_id': id, 'content': jsonEncode(content)});

    Map<String, dynamic> args;
    try {
      final raw = fn['arguments'];
      final decoded = raw is String && raw.trim().isNotEmpty ? jsonDecode(raw) : (raw ?? <String, dynamic>{});
      args = decoded is Map ? decoded.cast<String, dynamic>() : <String, dynamic>{};
    } on FormatException {
      reply.trace.add('$name: bad arguments');
      return answer({'error': 'Not run: the arguments were not valid JSON.'});
    }
    final tool = tools[name];
    if (tool == null) {
      reply.trace.add('$name: unknown tool');
      return answer({'error': 'Not run: there is no tool "$name". Tools: ${tools.keys.join(', ')}.'});
    }
    final question = tool.missing(args);
    if (question != null) {
      reply.trace.add('$name: missing → "$question"');
      return answer({
        'error': 'Not run: $question',
        'what_to_do': 'Ask the user, or use an id from the system message. Never guess.',
      });
    }
    if (tool.confirm) {
      if (reply.action != null) {
        // One Confirm card at a time: this one comes next.
        _queuedConfirms.add((tool, args, id));
        reply.trace.add('$name: next in line for Confirm');
        return; // the tool message is added when it is answered
      }
      _propose(reply, tool, args, toolCallId: id);
      return; // the tool message is added in [confirm]
    }
    try {
      final result = await tool.run(args);
      if (result.show) reply.results.add(result);
      reply.trace.add('$name → WeDriGo engine');
      answer({'result': result.text, ...result.data});
    } on Object catch (e) {
      reply.trace.add('$name: failed');
      answer({'error': 'The tool failed: ${_shortError(e)}'});
    }
  }

  /// Photos: the older one-shot JSON flow on the vision model (unchanged).
  Future<void> _photoTurn(ChatMessage user, ChatMessage reply) async {
    final decision = app.ai.available ? await _askModel(user) : null;
    if (decision == null) {
      reply.text = app.ai.available
          ? 'I could not read this photo. Try again closer, or describe the damage in words.'
          : 'Photos need the offline assistant. Download it in Settings → Offline assistant.';
    } else {
      reply.trace.add('AI (photo): ${decision.tool ?? 'reply only'}');
      reply.text = decision.say;
      reply.aiText = true;
      // A manager's photo job needs a site the user named: never a guessed one.
      if (_manager && !_namesSite(user.text)) decision.args.remove('site_id');
      if (decision.tool != null) await _useDirect(reply, tools[decision.tool]!, decision.args);
    }
    // So the tool-calling chat knows about the photo turn.
    if (usesTools) {
      conversation.add({'role': 'user', 'content': '${user.text} [photo attached]'});
      conversation.add({
        'role': 'assistant',
        'content': [
          reply.text,
          if (reply.result != null) 'Tool result: ${reply.result!.text}',
          if (reply.action != null) '(Confirm button shown: ${reply.action!.summary})',
        ].join('\n'),
      });
    }
  }

  /// Without the model: the keyword rules pick a tool.
  Future<void> _ruleTurn(ChatMessage user, ChatMessage reply) async {
    final routed = _ruleRoute(user.text);
    if (routed == null) {
      reply.text = _manager
          ? 'Try: "best days for a blade repair at Schonwohld", "draft a crane job at Suderdeich", '
              '"Crew 2 is off on Wednesday", "plan the week" or "crew status".'
          : 'Try: "can I do a tower inspection at Leiferde tomorrow?", "my jobs", "how long until I must be down?" or "help".';
      return;
    }
    reply.text = '';
    await _useDirect(reply, tools[routed.$1]!, routed.$2);
  }

  /// Runs a reading tool now, or asks to confirm one that changes something
  /// (photo and keyword turns).
  Future<void> _useDirect(ChatMessage reply, AgentTool tool, Map<String, dynamic> args) async {
    final question = tool.missing(args);
    if (question != null) {
      reply.text = [reply.text, question].where((s) => s.isNotEmpty).join(' ');
      reply.trace.add('${tool.name}: waiting for "$question"');
      return;
    }
    if (tool.confirm) {
      _propose(reply, tool, args);
      return;
    }
    final result = await tool.run(args);
    reply.trace.add('${tool.name} → WeDriGo engine');
    reply.results.add(result);
  }

  void _propose(ChatMessage reply, AgentTool tool, Map<String, dynamic> args, {String? toolCallId}) {
    final summary = switch (tool.name) {
      'report_damage' => 'Save damage report: ${args['component'] ?? 'turbine'}, ${args['damage']}',
      'call_for_help' => 'Alert ${_managerName()}: "${args['reason'] ?? 'help'}"',
      'schedule_job' => 'Schedule ${app.rules.tasks[_task(args)]!.label} at ${app.siteById(_site(args)!).label} '
          'on ${formatDate(dayOrNull(args['date'])!)} for '
          '${_people(args['people'])?.join(' and ') ?? 'two free technicians'} (the engine picks the safe slot)',
      'unassign_job' => () {
          final j = _job(args['job_id'])!;
          return 'Remove ${j.taskLabel} at ${j.siteLabel}, ${formatDate(siteDay(j.start))} ${formatSlot(j.start, j.end)}';
        }(),
      _ => tool.name,
    };
    reply.action = PendingAction(tool, args, summary, toolCallId: toolCallId);
    reply.trace.add('${tool.name}: waiting for your Confirm');
  }

  Future<void> confirm(ChatMessage m, bool yes) async {
    final action = m.action;
    if (action == null || action.confirmed != null) return;
    action.confirmed = yes;
    notifyListeners();
    ToolResult? result;
    String? error;
    if (!yes) {
      m.trace.add('${action.tool.name}: cancelled');
    } else {
      try {
        result = await action.tool.run(action.args);
        m.results.add(result);
        m.trace.add('${action.tool.name} → done');
      } on Object catch (e) {
        error = _shortError(e);
        m.trace.add('${action.tool.name}: failed');
      }
    }
    notifyListeners();

    final id = action.toolCallId;
    if (id == null) {
      // A keyword or photo action: tell the model what happened, as context.
      if (usesTools) {
        conversation.add({
          'role': 'assistant',
          'content': 'The user ${yes ? 'confirmed' : 'cancelled'}: ${action.summary}.'
              '${result == null ? '' : ' Result: ${result.text}'}',
        });
      }
      return;
    }
    conversation.add({
      'role': 'tool',
      'tool_call_id': id,
      'content': jsonEncode(!yes
          ? {'status': 'cancelled', 'result': 'The user tapped Cancel. Nothing was changed.'}
          : error != null
              ? {'status': 'failed', 'error': error}
              : {'status': 'done', 'result': result!.text, ...result.data}),
    });
    // The next action from the same answer gets its own Confirm card first.
    if (_queuedConfirms.isNotEmpty) {
      final (tool, args, callId) = _queuedConfirms.removeAt(0);
      final next = ChatMessage.assistant('Next:');
      _propose(next, tool, args, toolCallId: callId);
      messages.add(next);
      notifyListeners();
      return;
    }
    // The model continues in a new message.
    final follow = ChatMessage.assistant('…');
    messages.add(follow);
    busy = true;
    notifyListeners();
    try {
      await _runModel(follow);
    } on Object catch (e) {
      follow.text = 'The AI could not continue: ${_shortError(e)}';
    }
    busy = false;
    notifyListeners();
  }

  /// A new message while a model's action waits for Confirm: it was not
  /// confirmed. The model must get an answer for every tool call.
  void _dropOpenConfirms() {
    for (final (tool, _, callId) in _queuedConfirms) {
      conversation.add({
        'role': 'tool',
        'tool_call_id': callId,
        'content': jsonEncode({'status': 'not done', 'result': 'The user wrote a new message before confirming ${tool.name}.'}),
      });
    }
    _queuedConfirms.clear();
    for (final m in messages) {
      final a = m.action;
      if (a == null || a.confirmed != null || a.toolCallId == null) continue;
      a.confirmed = false;
      m.trace.add('${a.tool.name}: not confirmed');
      conversation.add({
        'role': 'tool',
        'tool_call_id': a.toolCallId,
        'content': jsonEncode({'status': 'not done', 'result': 'The user did not confirm and wrote a new message instead.'}),
      });
    }
  }

  /// The last message still waiting for Confirm, if any.
  ChatMessage? get waiting {
    for (final m in messages.reversed) {
      if (m.action != null && m.action!.confirmed == null) return m;
    }
    return null;
  }

  /// The answer without thinking text that leaked into it. Answers are bullet
  /// lines (chat_prompts.dart): when there are bullets, only the last block
  /// of bullet lines is kept, plus a question right after it.
  String _answerOnly(String text) {
    final clean = _plain(text.replaceAll(RegExp(r'<think>.*?</think>', dotAll: true), '')).trim();
    final lines = clean.split('\n');
    bool bullet(String l) => RegExp(r'^\s*([-•*]|\d+[.)])\s+').hasMatch(l);
    final last = lines.lastIndexWhere(bullet);
    if (last < 0) return clean;
    var first = last;
    while (first > 0 && (bullet(lines[first - 1]) || (lines[first - 1].trim().isNotEmpty && !bullet(lines[first - 1]) && lines[first - 1].startsWith('  ')))) {
      first--;
    }
    final block = lines.sublist(first, last + 1).map((l) => l.trimRight()).toList();
    final after = lines.sublist(last + 1).where((l) => l.trim().isNotEmpty).toList();
    if (after.length == 1 && after.first.trim().endsWith('?')) block.add(after.first.trim());
    return block.join('\n');
  }

  /// Bracketed weather values like "(12.3 m/s, limit 12 m/s)" or "(99 % against
  /// the 95 % limit)" are cut, unless the user asked for numbers: the engine
  /// card shows the values, the answer explains them in words.
  String _withoutValues(String text) {
    final asked = conversation.lastWhere((m) => m['role'] == 'user', orElse: () => const {})['content'];
    final wantsNumbers = asked is String &&
        RegExp(r'\b(numbers?|values?|exact(ly)?|how (much|strong|windy|high|wet|cold|humid))\b|m/s|%', caseSensitive: false)
            .hasMatch(asked);
    if (wantsNumbers) return text;
    return text
        .replaceAll(RegExp(r'\s*\([^()]*\d[^()]*(m/s|%|mm|°C|km/h|kn)[^()]*\)'), '')
        .replaceAllMapped(RegExp(r' +([.,;:])'), (m) => m[1]!);
  }

  /// Markdown the chat cannot show (**bold**, # headings) as plain text.
  String _plain(String text) => text
      .replaceAll(RegExp(r'\*\*|__'), '')
      .replaceAll(RegExp(r'^#{1,6}\s*', multiLine: true), '');

  String _shortError(Object e) {
    final s = '$e';
    return s.length <= 200 ? s : '${s.substring(0, 200)}…';
  }

  // ---------------------------------------------------------------- Model

  /// Everything the prompts need right now.
  ChatPromptContext promptContext() {
    final me = app.profile;
    final c = app.myActive;
    return ChatPromptContext(
      manager: _manager,
      userName: me?.name,
      crew: null,
      managerName: _managerName(),
      now: app.clock.now,
      today: app.clock.today,
      sites: siteList(app.rules),
      tasks: taskList(_allowedTasks),
      crews: _manager ? app.assignablePeople : const [],
      forecastDays: [
        for (final s in app.rules.sites.values)
          if (s.firstDay != null && s.lastDay != null)
            '${s.label} ${isoDay(s.firstDay!).substring(0, 10)} to ${isoDay(s.lastDay!).substring(0, 10)}',
      ],
      currentSite: () {
        final site = app.siteById(c?.siteId ?? app.form.siteId);
        return '${site.label} (${site.id})';
      }(),
      activeTask: c == null ? null : '${c.taskLabel} at ${c.siteLabel}, be down by ${formatClock(c.phoneDownBy)}',
      tools: tools.keys.toList(),
    );
  }

  /// The tool definitions sent with every call.
  List<Map<String, dynamic>> toolSpecs() => chatToolSpecs(
        tools.keys.toList(),
        siteIds: app.rules.sites.keys.toList(),
        taskIds: [for (final t in _allowedTasks) t.id],
      );

  /// What the next request would send (for the inspector).
  List<Map<String, dynamic>> nextRequestMessages() => [
        {'role': 'system', 'content': chatSystemPrompt(promptContext())},
        ...conversation,
      ];

  Future<_Decision?> _askModel(ChatMessage user) {
    final names = tools.keys.toSet();
    return app.ai.json(
      'agent',
      photoTurnPrompt(promptContext(), toolHelp: toolHelpLines(toolSpecs()), history: _history(user), userText: user.text),
      (j) {
        final say = j['say'];
        final tool = j['tool'];
        final args = j['args'];
        if (say is! String) return null;
        if (tool != null && (tool is! String || !names.contains(tool))) return null; // unknown tool: refused
        return _Decision(say.trim(), tool as String?, args is Map<String, dynamic> ? args : <String, dynamic>{});
      },
      image: user.image,
      maxOutputTokens: 350,
    );
  }

  /// The last 6 messages as text, for the photo prompt.
  String _history(ChatMessage user) => messages
      .where((m) => m != user && m.text != '…')
      .toList()
      .reversed
      .take(6)
      .toList()
      .reversed
      .map((m) => '${m.fromUser ? 'User' : 'Assistant'}: ${m.text}${m.image == null ? '' : ' [photo]'}'
          '${m.result == null ? '' : ' [Tool answer: ${_short(m.result!.text)}]'}')
      .join('\n');

  /// A tool answer on one line, at most 300 characters, for the chat history.
  String _short(String text) {
    final one = text.replaceAll('\n', ' ');
    return one.length <= 300 ? one : '${one.substring(0, 300)}…';
  }

  // ------------------------------------------------------- Keyword rules

  /// Without the model: a tool from keywords, its arguments from the Describe it rules.
  (String, Map<String, dynamic>)? _ruleRoute(String text) {
    final t = text.toLowerCase();
    final g = const RuleFormFiller().fill(text, rules: app.rules, today: app.clock.today, role: app.role);
    final args = <String, dynamic>{
      // No site named: the one open in the app, as the AI does.
      'site_id': g.siteId ?? app.myActive?.siteId ?? app.form.siteId,
      if (g.taskId != null) 'task_id': g.taskId,
      if (g.day != null) 'date': _iso(g.day!),
      if (g.day != null) 'from_date': _iso(g.day!),
      if (g.startMinutes != null) 'start_time': formatMinutes(g.startMinutes!),
    };
    bool any(List<String> words) => words.any(t.contains);
    if (_manager) {
      if (any(['status', 'who is on', 'where are', 'on a turbine'])) return ('technician_status', {});
      if (any(['free', 'available', 'busy', 'who can'])) return ('people_status', {if (g.day != null) 'date': _iso(g.day!)});
      if (any(['best day', 'best time', 'when can', 'when', 'earliest', 'which day', 'find'])) return ('find_best_days', args);
      if (any(['jobs', 'schedule', 'planned', 'plan'])) return ('list_jobs', {});
      return null;
    }
    if (any(['down by', 'time left', 'how long', 'status'])) return ('task_status', {});
    if (any(['job'])) return ('my_jobs', {});
    if (any(['weather', 'check', 'safe', 'can i', 'go '])) return ('check_weather', args);
    if (g.taskId != null || g.siteId != null) return ('check_weather', args);
    return null;
  }

  String _iso(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

class _Decision {
  final String say;
  final String? tool;
  final Map<String, dynamic> args;

  const _Decision(this.say, this.tool, this.args);
}
