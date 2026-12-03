// The assistant tab's agent: a chat that can call WeDriGo's own tools.
//
// How one turn works:
// 1. The on-device model reads the chat (and an optional photo) and replies
//    with JSON only: {"say": "...", "tool": "check_weather", "args": {...}}.
// 2. The JSON is checked: unknown tools, sites, tasks and technicians are refused.
// 3. Tools that only read (weather, jobs, status) run at once. Their answer
//    is the engine's own text, never the model's.
// 4. Tools that change something (draft a job, alert the supervisor) wait
//    for the user's Confirm.
// Without the model, simple keyword rules pick the tool instead.


import 'package:flutter/foundation.dart';

import '../core/config.dart';
import '../core/explain.dart';
import '../core/format.dart';
import '../core/rules.dart';
import '../data/control_room.dart';
import '../data/people.dart';
import '../data/repositories.dart' show DamageReport;
import '../state/app_state.dart';
import 'ai_tasks.dart';
import 'interfaces.dart';
import 'prompts.dart';

/// What a tool hands back: the text to show, and what to open with it.
class ToolResult {
  final String text;

  /// A check the user can open (and start the task from).
  final CheckResult? check;

  /// 'schedule' or 'jobs': a manager screen to open.
  final String? open;

  const ToolResult(this.text, {this.check, this.open});
}

class AgentTool {
  final String name;

  /// For the model: what it does and its arguments.
  final String help;

  /// True when it changes something: the user confirms first.
  final bool confirm;

  /// Checks the arguments. Returns a question for the user when something
  /// is missing, or null when [run] can go ahead.
  final String? Function(Map<String, dynamic> args) missing;

  final Future<ToolResult> Function(Map<String, dynamic> args) run;

  const AgentTool(this.name, this.help, {this.confirm = false, required this.missing, required this.run});
}

/// A step waiting for "Confirm".
class PendingAction {
  final AgentTool tool;
  final Map<String, dynamic> args;

  /// "Draft job: Blade delamination repair at Schonwohld".
  final String summary;

  /// null while waiting; true confirmed; false cancelled.
  bool? confirmed;

  PendingAction(this.tool, this.args, this.summary);
}

class ChatMessage {
  final bool fromUser;
  String text;
  final Uint8List? image;

  /// "check_weather → engine" lines, shown small under the answer.
  final List<String> trace = [];

  PendingAction? action;
  ToolResult? result;

  /// True when the text came from the model (shown as an AI suggestion).
  bool aiText = false;

  ChatMessage.user(this.text, {this.image}) : fromUser = true;
  ChatMessage.assistant(this.text) : fromUser = false, image = null;
}

class AssistantAgent extends ChangeNotifier {
  final AppState app;

  AssistantAgent(this.app);

  final List<ChatMessage> messages = [];
  bool busy = false;

  void clear() {
    messages.clear();
    notifyListeners();
  }

  bool get _manager => app.role == Role.manager;

  // ----------------------------------------------------------------- Tools

  Map<String, AgentTool> get tools => {for (final t in _manager ? _managerTools : _technicianTools) t.name: t};

  late final List<AgentTool> _technicianTools = [
    AgentTool(
      'check_weather',
      'check_weather(site_id, task_id, date?, start_utc?): the engine\'s Go/Delay/No-Go and "be down by" for one task on one day.',
      missing: (a) => _site(a) == null
          ? 'Which site?'
          : _task(a) == null
              ? 'Which task?'
              : null,
      run: _checkWeather,
    ),
    AgentTool('task_status', 'task_status(): the task in progress, "be down by" and time left.', missing: (_) => null, run: (_) async => _taskStatus()),
    AgentTool('my_jobs', 'my_jobs(): jobs the site manager assigned to me.', missing: (_) => null, run: (_) async => _myJobs()),
    AgentTool(
      'report_damage',
      'report_damage(component, damage, severity: low|medium|high, task_id?, site_id?): sends a damage report (with the photo) to the site manager and drafts the repair job in their Jobs this week. Use after a photo of turbine damage.',
      confirm: true,
      missing: (a) => _text(a['damage']) == null ? 'What damage do you see?' : null,
      run: _reportDamage,
    ),
    AgentTool(
      'check_sky',
      'check_sky(seen: clear|cloudy|fog|low_cloud|rain|snow|ice|storm_clouds|lightning, note, site_id?, task_id?): after a photo of the sky or horizon, compares what is seen with the forecast check.',
      missing: (a) => _task(a) == null && app.myActive == null && app.form.taskId == null ? 'Which task are you about to do?' : null,
      run: _checkSky,
    ),
    AgentTool(
      'call_for_help',
      'call_for_help(reason): alerts the supervisor now. Use for injury, being stuck, emergency or any danger.',
      confirm: true,
      missing: (_) => null,
      run: _callForHelp,
    ),
  ];

  late final List<AgentTool> _managerTools = [
    AgentTool(
      'find_best_days',
      'find_best_days(site_id, task_id, from_date?): the engine checks the next 5 days for one task.',
      missing: (a) => _site(a) == null
          ? 'Which site?'
          : _task(a) == null
              ? 'Which task?'
              : null,
      run: _findBestDays,
    ),
    AgentTool(
      'draft_job',
      'draft_job(task_id, site_id, count?, earliest?, deadline?): adds a job to "Jobs this week".',
      confirm: true,
      missing: (a) => _task(a) == null
          ? 'Which task?'
          : _site(a) == null
              ? 'Which site?'
              : null,
      run: _draftJob,
    ),
    AgentTool(
      'technician_unavailable',
      'technician_unavailable(name, date): a technician cannot work that day; the week is planned again.',
      confirm: true,
      missing: (a) => _technician(a['name']) == null
          ? 'Which technician?'
          : dayOrNull(a['date']) == null
              ? 'Which day?'
              : null,
      run: _technicianUnavailable,
    ),
    AgentTool(
      'repair_check',
      'repair_check(report_id, done: yes|no|unclear, note): after a photo of a finished repair, compares it with the damage report and saves a short "repair done?" note for the records.',
      confirm: true,
      missing: (a) => _report(a) == null ? 'Which damage report is this repair for?' : null,
      run: _repairCheck,
    ),
    AgentTool(
      'check_booking',
      'check_booking(site_id, dates: ["YYYY-MM-DD", ...], task_id?, start_utc?): after a photo of a crane or vessel booking sheet, the engine checks the weather on each booked day (task defaults to crane operation).',
      missing: (a) => _site(a) == null
          ? 'Which site is the booking for?'
          : _dates(a).isEmpty
              ? 'Which days are booked?'
              : null,
      run: _checkBooking,
    ),
    AgentTool('plan_week', 'plan_week(): the planner schedules "Jobs this week" over 5 days.', missing: (_) => null, run: (_) => _planWeek()),
    AgentTool('technician_status', 'technician_status(): who is on a turbine now and who needs attention.', missing: (_) => null, run: (_) async => _technicianStatus()),
  ];

  // ------------------------------------------------------- Argument checks

  String? _site(Map<String, dynamic> a) => siteOrNull(a['site_id'], app.rules);

  String? _task(Map<String, dynamic> a) =>
      taskOrNull(a['task_id'], {for (final t in app.rules.tasks.values) if (_manager || t.role == Role.technician) t.id});

  /// True when [text] names a site (its first 4 letters are enough).
  bool _namesSite(String text) =>
      app.rules.sites.values.any((s) => text.toLowerCase().contains(s.label.toLowerCase().substring(0, 4)));

  String? _text(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;

  /// The damage report named by report_id, or the only one there is.
  DamageReport? _report(Map<String, dynamic> a) {
    final all = app.myDamageReports;
    return all.where((r) => r.id == a['report_id']).firstOrNull ?? (all.length == 1 ? all.first : null);
  }

  /// The booked days, at most 7.
  List<DateTime> _dates(Map<String, dynamic> a) {
    final v = a['dates'];
    return [if (v is List) for (final d in v) ?dayOrNull(d)].take(7).toList();
  }

  /// A technician's full or first name → their full name.
  String? _technician(Object? v) {
    if (v is! String) return null;
    final s = v.trim().toLowerCase();
    if (s.isEmpty) return null;
    for (final c in app.technicians) {
      final name = c.name.toLowerCase();
      if (s == name || s.contains(name.split(' ').first)) return c.name;
    }
    return null;
  }

  // ----------------------------------------------------- Technician tools

  Future<ToolResult> _checkWeather(Map<String, dynamic> a) async {
    final site = app.siteById(_site(a)!);
    final task = app.rules.tasks[_task(a)]!;
    final asked = dayOrNull(a['date']) ?? app.clock.today;
    final day = site.clampDay(asked);
    final start = startOrNull(a['start_utc']) ?? workStartMinutes;
    final r = await app.runCheck(site: site, task: task, day: day, startMinutes: start);
    final x = r.assessment;
    final slot = x.workSlot;
    final head = slot == null
        ? 'NO-GO for ${task.name} at ${site.label}, ${formatDate(day)}: no safe window in working hours.'
        : '${x.decision.label.toUpperCase()} for ${task.name} at ${site.label}, ${formatDate(day)}: '
            '${formatSlot(slot.start, slot.end)}. Be down by ${formatClock(slot.end)}.';
    return ToolResult('${_movedNote(site, asked, day)}$head\n${whyText(x)}', check: r);
  }

  ToolResult _taskStatus() {
    final c = app.myActive;
    if (c == null) return const ToolResult('No task in progress.');
    final left = c.phoneDownBy.difference(app.clock.now);
    return ToolResult('${c.taskLabel} at ${c.siteLabel}. Be down by ${formatClock(c.phoneDownBy)} '
        '(${left.isNegative ? 'overdue' : '${formatDuration(left)} left'}). '
        'Climb-down alarm at ${formatClock(c.climbDownAt)}.');
  }

  ToolResult _myJobs() {
    final jobs = app.myJobs;
    if (jobs.isEmpty) return const ToolResult('No jobs assigned to you.');
    return ToolResult([
      for (final j in jobs) '• ${j.taskLabel} at ${j.siteLabel}, ${formatDate(j.start)} ${formatSlot(j.start, j.end)}',
    ].join('\n'));
  }

  Future<ToolResult> _reportDamage(Map<String, dynamic> a) async {
    final siteId = _site(a) ?? app.myActive?.siteId ?? app.form.siteId;
    final site = app.siteById(siteId);
    final taskId = _task(a) ?? taskOrNull(a['task_id'], app.rules.tasks.keys.toSet());
    final task = taskId == null || taskId == siteAccessTaskId ? null : app.rules.tasks[taskId];
    final severity = const {'low', 'medium', 'high'}.contains(a['severity']) ? a['severity'] as String : 'unknown';
    final r = await app.addDamageReport(
      site: site,
      component: _text(a['component']) ?? 'Turbine',
      damage: _text(a['damage'])!,
      severity: severity,
      task: task,
      photo: a['_photo'] as Uint8List?,
    );
    final manager = siteManagerOf(app.profile).name;
    return ToolResult('Report sent to $manager: ${r.summary} at ${site.label}${r.photo == null ? '' : ', with the photo'}.\n'
        '${task == null ? '$manager decides the repair.' : 'Draft job "${task.name}" added to $manager\'s Jobs this week. '
            'The planner finds a safe day and a free technician; $manager confirms it.'}');
  }

  /// Fog, ice, storm clouds…: things a photo can show that make climbing
  /// unsafe even when the forecast says Go.
  static const _riskySky = {'fog', 'low_cloud', 'rain', 'snow', 'ice', 'storm_clouds', 'lightning'};

  Future<ToolResult> _checkSky(Map<String, dynamic> a) async {
    final active = app.myActive;
    final site = app.siteById(_site(a) ?? active?.siteId ?? app.form.siteId);
    final task = app.rules.tasks[_task(a) ?? active?.taskId ?? app.form.taskId]!;
    final now = app.clock.now;
    final minutes = now.hour * 60 + now.minute;
    final start = minutes < workStartMinutes || minutes >= workEndMinutes ? workStartMinutes : minutes - minutes % 10;
    final day = site.clampDay(app.clock.today);
    final r = await app.runCheck(site: site, task: task, day: day, startMinutes: start);
    final x = r.assessment;
    final seen = (_text(a['seen']) ?? 'unclear').toLowerCase();
    final note = _text(a['note']);
    final what = '${seen.replaceAll('_', ' ')}${note == null ? '' : ' ($note)'}';
    final forecast = '${x.decision.label.toUpperCase()} for ${task.name} at ${site.label}, ${formatDate(day)}'
        '${x.workSlot == null ? '' : ' ${formatSlot(x.workSlot!.start, x.workSlot!.end)}'}';
    final manager = siteManagerOf(app.profile).name;
    final String text;
    if (x.workSlot == null) {
      text = 'Forecast: $forecast. Your photo shows $what. The No-Go stays: do not climb.';
    } else if (_riskySky.contains(seen)) {
      text = 'Forecast: $forecast. But your photo shows $what, which the forecast does not show. '
          'Do not climb yet: tell $manager and let a person decide. A photo never turns a No-Go into a Go; '
          'here it is a reason to wait.';
    } else {
      text = 'Forecast: $forecast. Your photo shows $what, which matches the forecast. '
          'Keep watching the sky; the forecast decision stands.';
    }
    return ToolResult(text, check: r);
  }

  Future<ToolResult> _callForHelp(Map<String, dynamic> a) async {
    final reason = _text(a['reason']) ?? 'Help requested from the assistant';
    if (app.myActive != null) {
      await app.reportProblem(reason);
    } else {
      await app.room.helpRequest(app.profile?.name ?? 'Technician', reason);
    }
    final manager = siteManagerOf(app.profile);
    return ToolResult('${manager.name} has been alerted (simulated): "$reason". '
        'If you can, call ${manager.phone}.');
  }

  /// Said first when the site's forecast does not cover the day asked for.
  String _movedNote(Site site, DateTime asked, DateTime used) => asked == used
      ? ''
      : '${site.label} only has forecast data for ${site.rangeLabel}, so I checked ${formatDate(used)} '
          'instead of ${formatDate(asked)}.\n';

  // -------------------------------------------------------- Manager tools

  Future<ToolResult> _findBestDays(Map<String, dynamic> a) async {
    final site = app.siteById(_site(a)!);
    final task = app.rules.tasks[_task(a)]!;
    final asked = dayOrNull(a['from_date']) ?? app.clock.today;
    final from = site.clampDay(asked);
    final week = await app.checkDays(site, task, from, plannerDays);
    final lines = [
      for (final d in week.days)
        '• ${formatDate(d.day)}: ${d.assessment == null ? 'no forecast' : d.assessment!.workSlot == null ? 'No-Go' : '${d.assessment!.decision.label} ${formatSlot(d.assessment!.workSlot!.start, d.assessment!.workSlot!.end)}'}',
    ];
    final best = week.bestDay;
    return ToolResult('${_movedNote(site, asked, from)}${task.name} at ${site.label}:\n${lines.join('\n')}\n'
        '${best == null ? 'No safe day in these 5 days.' : 'Best: ${formatDate(best.day)}.'}');
  }

  Future<ToolResult> _draftJob(Map<String, dynamic> a) async {
    final task = app.rules.tasks[_task(a)]!;
    final site = app.siteById(_site(a)!);
    final count = a['count'] is num ? (a['count'] as num).round().clamp(1, 5) : 1;
    final earliest = dayOrNull(a['earliest']), deadline = dayOrNull(a['deadline']);
    final wasEmpty = app.weekJobs.isEmpty;
    for (var i = 0; i < count; i++) {
      app.addWeekJob(task, site, earliest: earliest, deadline: deadline);
    }
    var text = 'Added ${count == 1 ? '' : '$count × '}${task.name} at ${site.label} to Jobs this week';
    if (earliest != null && earliest == deadline) text += ' for ${formatDate(earliest)}. The planner picks the safe time that day';
    text += ' (${app.weekJobs.length} jobs now).';
    // The planner only plans its 5-day week: move it, or say so.
    final last = app.weekFrom.add(const Duration(days: plannerDays - 1));
    if (earliest != null && (earliest.isBefore(app.weekFrom) || earliest.isAfter(last))) {
      if (wasEmpty) {
        app.setWeekFrom(earliest);
        text += ' The planned week now starts on ${formatDate(earliest)}.';
      } else {
        text += ' Note: ${formatDate(earliest)} is outside the planned week (${formatDate(app.weekFrom)} to '
            '${formatDate(last)}). Change "From" in Jobs this week to plan it.';
      }
    }
    return ToolResult('$text Say "plan the week" to schedule it.', open: 'jobs');
  }

  Future<ToolResult> _repairCheck(Map<String, dynamic> a) async {
    final r = _report(a)!;
    final done = const {'yes', 'no'}.contains(a['done']) ? a['done'] as String : 'unclear';
    final note = [
      'Repair done? $done.',
      ?_text(a['note']),
      '(AI suggestion from the photo, ${formatDate(app.clock.now)} ${formatClock(app.clock.now)}, '
          'confirmed by ${app.profile?.name ?? 'the manager'})',
    ].join(' ');
    await app.saveRepairNote(r, note);
    return ToolResult("Saved to ${r.technician}'s report (${r.summary}, ${r.siteLabel}):\n$note");
  }

  Future<ToolResult> _checkBooking(Map<String, dynamic> a) async {
    final site = app.siteById(_site(a)!);
    final task = app.rules.tasks[_task(a) ?? 'crane_operation'] ?? app.rules.tasks.values.first;
    final start = startOrNull(a['start_utc']) ?? workStartMinutes;
    final lines = <String>[];
    var bad = 0;
    for (final asked in _dates(a)) {
      final day = site.clampDay(asked);
      final r = await app.runCheck(site: site, task: task, day: day, startMinutes: start);
      final x = r.assessment;
      final slot = x.workSlot;
      final moved = day == asked ? '' : ' (no forecast for ${formatDate(asked)}, checked ${formatDate(day)})';
      if (slot == null) bad++;
      lines.add('• ${formatDate(day)}$moved: ${slot == null ? 'NO-GO. ${whyText(x)}' : '${x.decision.label} ${formatSlot(slot.start, slot.end)}'}');
    }
    return ToolResult('${task.name} at ${site.label}, booked days:\n${lines.join('\n')}\n'
        '${bad == 0 ? 'Every booked day has a safe window.' : '$bad booked day(s) have no safe window: move the booking, or ask for the best days.'}');
  }

  Future<ToolResult> _technicianUnavailable(Map<String, dynamic> a) async {
    final name = _technician(a['name'])!;
    final day = dayOrNull(a['date'])!;
    app.setTechnicianOff(name, day);
    final last = app.weekFrom.add(const Duration(days: plannerDays - 1));
    if (day.isBefore(app.weekFrom) || day.isAfter(last)) {
      return ToolResult('$name is off on ${formatDate(day)}. Saved, but that day is outside the planned week '
          '(${formatDate(app.weekFrom)} to ${formatDate(last)}), so the plan does not change.');
    }
    if (app.weekJobs.isEmpty) return ToolResult('$name is off on ${formatDate(day)}. It counts when you plan the week.');
    final plan = await app.makeSchedule();
    return ToolResult('$name is off on ${formatDate(day)}. Planned again: ${_planSummary(plan.placed.length, plan.unplaced.length)}',
        open: 'schedule');
  }

  Future<ToolResult> _planWeek() async {
    if (app.weekJobs.isEmpty) return const ToolResult('No jobs this week yet. Add some first, for example "draft a blade repair at Schonwohld".');
    final plan = await app.makeSchedule();
    final lines = [
      for (final p in plan.placed) '• ${formatDate(p.day)} ${formatSlot(p.slot.start, p.slot.end)}: ${p.job.task.name} at ${p.job.site.label}, ${p.technician}',
      for (final u in plan.unplaced) '• Not scheduled: ${u.job.task.name} at ${u.job.site.label}. ${u.reason}',
    ];
    return ToolResult('${_planSummary(plan.placed.length, plan.unplaced.length)}\n${lines.join('\n')}', open: 'schedule');
  }

  String _planSummary(int placed, int unplaced) => '$placed of ${placed + unplaced} jobs scheduled.';

  ToolResult _technicianStatus() {
    final now = app.clock.now;
    final active = app.room.active;
    if (active.isEmpty) return const ToolResult('No technician is on a turbine right now.');
    String status(CheckIn c) => switch (c.statusAt(now)) {
          TechnicianStatus.ok => 'working',
          TechnicianStatus.climbingDown => 'climbing down',
          TechnicianStatus.noReply => 'NO REPLY to the alert',
          TechnicianStatus.overdue => 'OVERDUE',
          TechnicianStatus.done => 'down',
        };
    return ToolResult([
      for (final c in active) '• ${c.technician}: ${c.taskLabel} at ${c.siteLabel}, ${status(c)}, down by ${formatClock(c.mustBeDownBy)}',
    ].join('\n'));
  }

  // ------------------------------------------------------------- One turn

  /// Handles one user message (text, a photo, or both).
  Future<ChatMessage> send(String text, {Uint8List? image}) async {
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
    busy = false;
    notifyListeners();
    return reply;
  }

  Future<void> _answer(ChatMessage user, ChatMessage reply) async {
    // Safety words never wait for the model.
    if (!_manager && hasKeyword(user.text.toLowerCase().replaceAll('no problem', ''), problemWords)) {
      reply.text = 'Do you want me to alert your supervisor now?';
      _propose(reply, tools['call_for_help']!, {'reason': user.text});
      return;
    }

    final decision = app.ai.available ? await _askModel(user) : null;
    if (decision != null) {
      reply.trace.add('AI: ${decision.tool ?? 'reply only'}');
      reply.text = decision.say;
      reply.aiText = true;
      // A manager's photo job needs a site the user named: never a guessed one.
      // A site or task the user named in words wins over the model's guess
      // (it once sent "blade replacement" for "blade repair").
      final named = const RuleFormFiller().fill(user.text, rules: app.rules, today: app.clock.today, role: app.role);
      if (named.siteId != null) decision.args['site_id'] = named.siteId;
      if (named.taskId != null) decision.args['task_id'] = named.taskId;
      if (decision.tool == 'draft_job' && user.image != null && !_namesSite(user.text)) decision.args.remove('site_id');
      // The photo goes with the damage report to the manager.
      if (user.image != null) decision.args['_photo'] = user.image;
      if (decision.tool != null) await _use(reply, tools[decision.tool]!, decision.args);
      return;
    }
    if (user.image != null) {
      reply.text = app.ai.available
          ? 'I could not read this photo. Try again closer, or describe the damage in words.'
          : 'Photos need the offline assistant. Download it in Settings → Offline assistant.';
      return;
    }
    reply.trace.add(app.ai.available ? 'AI answer rejected → keyword rules' : 'No AI → keyword rules');
    final routed = _ruleRoute(user.text);
    if (routed == null) {
      reply.text = _manager
          ? 'Try: "best days for a blade repair at Schonwohld", "draft a crane job at Suderdeich", '
              '"Max is off on Wednesday", "plan the week" or "who is on a turbine".'
          : 'Try: "can I do a tower inspection at Leiferde tomorrow?", "my jobs", "how long until I must be down?" or "help".';
      return;
    }
    reply.text = '';
    await _use(reply, tools[routed.$1]!, routed.$2);
  }

  /// Runs a reading tool now, or asks to confirm one that changes something.
  Future<void> _use(ChatMessage reply, AgentTool tool, Map<String, dynamic> args) async {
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
    reply.result = result;
  }

  void _propose(ChatMessage reply, AgentTool tool, Map<String, dynamic> args) {
    final summary = switch (tool.name) {
      'report_damage' => 'Send to ${siteManagerOf(app.profile).name}: ${args['component'] ?? 'turbine'}, ${args['damage']}'
          '${_task(args) == null ? '' : ' → draft "${app.rules.tasks[_task(args)]!.name}"'}',
      'repair_check' => "Save on ${_report(args)!.technician}'s report (${_report(args)!.summary}): repair done? ${args['done'] ?? 'unclear'}",
      'call_for_help' => 'Alert ${siteManagerOf(app.profile).name}: "${args['reason'] ?? 'help'}"',
      'draft_job' => 'Add ${args['count'] is num && (args['count'] as num) > 1 ? '${args['count']} × ' : ''}'
          '${app.rules.tasks[_task(args)]!.name} at ${app.siteById(_site(args)!).label} to Jobs this week',
      'technician_unavailable' => '${_technician(args['name'])} is off on ${formatDate(dayOrNull(args['date'])!)}',
      _ => tool.name,
    };
    reply.action = PendingAction(tool, args, summary);
    reply.trace.add('${tool.name}: waiting for your Confirm');
  }

  Future<void> confirm(ChatMessage m, bool yes) async {
    final action = m.action;
    if (action == null || action.confirmed != null) return;
    action.confirmed = yes;
    notifyListeners();
    if (!yes) {
      m.trace.add('${action.tool.name}: cancelled');
    } else {
      m.result = await action.tool.run(action.args);
      m.trace.add('${action.tool.name} → done');
    }
    notifyListeners();
  }

  /// The last message still waiting for Confirm, if any.
  ChatMessage? get waiting {
    for (final m in messages.reversed) {
      if (m.action != null && m.action!.confirmed == null) return m;
    }
    return null;
  }

  // ---------------------------------------------------------------- Model

  Future<_Decision?> _askModel(ChatMessage user) {
    final names = tools.keys.toSet();
    return app.ai.json(
      'agent',
      _prompt(user),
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

  String _prompt(ChatMessage user) {
    final me = app.profile;
    final today = app.clock.today;
    final tasks = [for (final t in app.rules.tasks.values) if (_manager || t.role == Role.technician) t];
    // The last 6 messages, with each tool's answer, so follow-ups like
    // "ok, book it for that day" know the site, task and date.
    final history = messages
        .where((m) => m != user && m.text != '…')
        .toList()
        .reversed
        .take(6)
        .toList()
        .reversed
        .map((m) => '${m.fromUser ? 'User' : 'Assistant'}: ${m.text}${m.image == null ? '' : ' [photo]'}'
            '${m.result == null ? '' : ' [Tool answer: ${_short(m.result!.text)}]'}')
        .join('\n');
    final reports = app.myDamageReports;
    final d1 = isoDay(today.add(const Duration(days: 1))).substring(0, 10);
    final d3 = isoDay(today.add(const Duration(days: 3))).substring(0, 10);
    // Worked examples (few-shot), one of them a follow-up. Left out with a
    // photo, to keep the prompt small for the phone's model.
    final examples = user.image != null
        ? ''
        : _manager
            ? '''
Examples:
User: when's the best time to swap a blade at natenstedt
{"say": "Let me check the next days.", "tool": "find_best_days", "args": {"site_id": "natenstedt", "task_id": "blade_replacement"}}
User: ok book it for the best day   (after a find_best_days answer for $d3)
{"say": "Adding it for that day.", "tool": "draft_job", "args": {"task_id": "blade_replacement", "site_id": "natenstedt", "earliest": "$d3", "deadline": "$d3"}}
User: we need 2 tower checks at leiferde before $d3
{"say": "Adding two tower inspections.", "tool": "draft_job", "args": {"task_id": "tower_inspection", "site_id": "leiferde", "count": 2, "deadline": "$d3"}}
User: sara can't come in tomorrow
{"say": "Noted.", "tool": "technician_unavailable", "args": {"name": "Sara Klein", "date": "$d1"}}
User: need a crane job
{"say": "At which site?", "tool": null, "args": {}}
'''
            : '''
Examples:
User: can i go up at leiferde tmrw for the tower check?
{"say": "Checking tomorrow at Leiferde.", "tool": "check_weather", "args": {"site_id": "leiferde", "task_id": "tower_inspection", "date": "$d1"}}
User: how's the wind looking
{"say": "Which site and which task?", "tool": null, "args": {}}
User: suderdeich, blade repair, around 10   (follow-up to the question above)
{"say": "Checking blade repair at Suderdeich.", "tool": "check_weather", "args": {"site_id": "suderdeich", "task_id": "blade_delamination_repair", "start_utc": "10:00"}}
User: theres oil dripping from the gearbox
{"say": "That looks like a gearbox oil leak. Keep clear of it and report it.", "tool": "report_damage", "args": {"component": "gearbox", "damage": "oil leak", "severity": "medium"}}
User: schedule the blade repair for friday
{"say": "Planning jobs is your site manager's work. I can check Friday's weather for you, or report the damage so they plan it.", "tool": null, "args": {}}
''';
    return '''
You are the WeDriGo assistant on the phone of a wind turbine ${_manager ? 'site manager' : 'technician (${me?.name ?? 'technician'})'}.
Reply with JSON only: {"say": string, "tool": string or null, "args": object}
Rules:
- You never decide whether work is safe. Go, No-Go, weather windows and "be down by" come only from the tools. Never guess them.
- "say" is 1 or 2 short sentences. When you call a tool, "say" only introduces it.
- Use the chat so far: "it", "that day", "there" and short answers like "Suderdeich" refer to earlier messages.
${_manager ? '''- Photo of a finished repair: in "say" say whether it looks repaired, as a suggestion. Then call repair_check with the damage report it fits: done "no" when the damage is still visible, "yes" when the surface looks repaired, "unclear" only when the photo does not show the spot.
- Photo of a crane, vessel or work booking sheet: read every booked date and the site, then call check_booking.
- Photo of turbine damage: technicians report damage. Name the likely problem; use draft_job only if the manager asks for a job.
''' : '''- Photo of turbine damage (crack, erosion, lightning mark, oil leak): in "say" name the likely problem, its severity and one safe next step, as a suggestion a person must check. Then call report_damage with the repair task_id.
- Photo of the sky, clouds, fog or horizon: in "say" say what you see. Then call check_sky with "seen", and site_id and task_id when the user names them.
'''}- Damage described in words: ${_manager ? 'call draft_job with the repair task' : 'call report_damage (site and task are optional)'}.
${_manager ? '''- "Who is working", "on a turbine", "where is everyone": call technician_status (no site needed).
- "Schedule/book/add it for a day": call draft_job with earliest and deadline set to that day. The planner picks the time.
- "Plan the week", "make the schedule": call plan_week.
''' : '''- "How long", "time left", "when must I be down": call task_status.
- Only the site manager plans and books jobs. If asked to schedule, say so and offer a weather check for that day. After a Go you can open the result and start the task.
'''}- Only for a weather check or a job: if the site or task is missing, ask in "say" and use tool null.
- Dates: for today, tomorrow or a weekday, copy the date from this list. Never compute it.
${[for (var i = 0; i < 8; i++) '${formatDate(today.add(Duration(days: i))).split(' ').first} ${isoDay(today.add(Duration(days: i)))}'].join(', ')} (the first is today).
A date like "29 June" without a year is in ${today.year}: write ${today.year}-06-29.
Working hours $workingHoursText. Times as HH:MM UTC.
Site ids: ${siteList(app.rules)}
Task ids: ${taskList(tasks)}
${_manager ? 'Technicians: ${[for (final c in app.technicians) c.name].join(', ')}\n' : ''}${_manager && reports.isNotEmpty ? 'Damage reports: ${[for (final r in reports.take(5)) '${r.id} = ${r.summary} at ${r.siteLabel} by ${r.technician}${r.repairNote == null ? '' : ' (repair noted)'}'].join('; ')}\n' : ''}Tools:
${[for (final t in tools.values) '- ${t.help}'].join('\n')}
$examples${history.isEmpty ? '' : 'Chat so far:\n$history\n'}User: ${user.text.isEmpty ? '(photo)' : user.text}${user.image == null ? '' : ' [photo attached]'}
JSON:''';
  }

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
      if (g.siteId != null) 'site_id': g.siteId,
      if (g.taskId != null) 'task_id': g.taskId,
      if (g.day != null) 'date': _iso(g.day!),
      if (g.day != null) 'from_date': _iso(g.day!),
      if (g.startMinutes != null) 'start_utc': formatMinutes(g.startMinutes!),
    };
    bool any(List<String> words) => words.any(t.contains);
    if (_manager) {
      if (any(['off', 'sick', 'unavailable', 'not available', 'holiday'])) {
        // A technician's first name, like "Sara".
        final name = [for (final c in app.technicians) if (t.contains(c.name.split(' ').first.toLowerCase())) c.name].firstOrNull;
        return ('technician_unavailable', {'name': name, if (g.day != null) 'date': _iso(g.day!)});
      }
      if (any(['plan the week', 'plan week', 'schedule', 're-plan', 'replan'])) return ('plan_week', {});
      if (any(['status', 'who is', 'where are', 'on a turbine'])) return ('technician_status', {});
      if (any(['best day', 'best time', 'when can', 'when', 'earliest', 'which day', 'find'])) return ('find_best_days', args);
      if (g.taskId != null) return ('draft_job', args);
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
