import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

import '../ai/agent.dart';
import '../ai/on_device_ai.dart';
import '../core/config.dart';
import '../core/crews.dart';
import '../core/engine.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/rules.dart';
import '../core/scenarios.dart';
import '../core/week_planner.dart';
import '../core/weather.dart';
import '../data/alarms.dart';
import '../data/control_room.dart';
import '../data/decision_log.dart';
import '../data/demo_clock.dart';
import '../data/repositories.dart';
import '../data/people.dart';
import '../data/server_config.dart';

/// The technician's Plan form.
class TechnicianForm {
  String siteId;
  DateTime day;
  int startMinutes;
  String taskId;

  TechnicianForm({required this.siteId, required this.day, required this.startMinutes, required this.taskId});
}

/// The manager's Plan form. Working hours are fixed (config.dart).
class ManagerForm {
  String siteId;
  DateTime fromDay;
  int lookAheadDays;
  String taskId;

  ManagerForm({
    required this.siteId,
    required this.fromDay,
    required this.taskId,
    this.lookAheadDays = 5,
  });
}

/// One line of the "Run all 12 scenarios" table: one day of one scenario.
class ScenarioRow {
  final Scenario scenario;
  final DateTime day;

  /// Null when there was no forecast for that day.
  final Assessment? assessment;
  final String? error;

  const ScenarioRow(this.scenario, this.day, this.assessment, {this.error});

  String get verdict => assessment?.decision.label ?? 'No data';

  /// The suitable window, e.g. "08:00–17:00", or empty.
  String get window {
    final w = assessment?.suitableWindow;
    return w == null ? '' : '${formatClockShort(w.start)}–${formatClockShort(w.end)}';
  }

  /// The first limit broken at the planned start, e.g.
  /// "wg_100m 13.2 m/s at 08:00 (limit <= 12)", or empty on a Go.
  String get firstBroken {
    final a = assessment;
    if (a == null) return error ?? '';
    if (a.decision == Decision.go) return '';
    final step = a.plannedBreach;
    if (step == null) return '';
    final b = step.breaches.first;
    final value = b.value == null ? 'no data' : '${formatNumber(b.value!)}${b.rule.unitSuffix}';
    return '${b.rule.variable} $value at ${formatClockShort(step.time)} (limit ${b.rule.limitText})';
  }

  /// "4 · Blade delamination repair · Schonwohld · Attempt 1".
  String get title => '${scenario.number} · ${assessment?.task.name ?? scenario.taskId} · Attempt ${scenario.attempt}';
}

/// A finished check, ready for the result screen.
class CheckResult {
  final Assessment assessment;
  final ForecastSnapshot snapshot;

  /// Set when the check was for a job from the manager.
  final String? assignedJobId;

  const CheckResult(this.assessment, this.snapshot, {this.assignedJobId});
}

/// One day in the manager's week view. [assessment] is null without data.
class DayResult {
  final DateTime day;
  final Assessment? assessment;

  const DayResult(this.day, this.assessment);
}

class WeekResult {
  final Site site;
  final TaskRule task;
  final List<DayResult> days;
  final ForecastSnapshot snapshot;

  const WeekResult(this.site, this.task, this.days, this.snapshot);

  /// The earliest Go day, else the earliest Delay day.
  DayResult? get bestDay {
    for (final d in days) {
      if (d.assessment?.decision == Decision.go) return d;
    }
    for (final d in days) {
      if (d.assessment?.decision == Decision.delay) return d;
    }
    return null;
  }
}

/// Everything the screens share. One instance, provided at the top of the app.
class AppState extends ChangeNotifier {
  final RuleSet rules;
  final ForecastCache cache;
  final DecisionLog log;
  final DemoClock clock;
  final ControlRoom room;
  final ClimbDownAlarm alarm;
  final ProfileRepository profiles;
  final JobsRepository jobsRepository;

  /// The on-device assistant (Gemma 4 E2B). Optional: everything works without it.
  final OnDeviceAi ai = OnDeviceAi();

  /// The Assistant tab's chat agent (tools on top of [ai], keyword rules without it).
  late final AssistantAgent assistant = AssistantAgent(this);

  /// Damage reports saved from the assistant (photo or words).
  final List<String> damageReports = [];

  AppState._({
    required this.rules,
    required this.cache,
    required this.log,
    required this.clock,
    required this.room,
    required this.alarm,
    required this.profiles,
    required this.jobsRepository,
  });

  Profile? profile;
  Role role = Role.technician;
  List<AssignedJob> assigned = [];
  late TechnicianForm tech;
  late ManagerForm manager;

  /// The organisers' 12 test scenarios.
  List<Scenario> scenarios = [];

  /// Crews and their skills, from assets/crews.csv.
  List<Crew> crews = [];

  /// The forecast copy behind the last check, for the "Forecast updated" line.
  ForecastSnapshot? lastSnapshot;

  /// The task just finished, shown on the "Task finished" screen.
  CheckIn? finished;

  /// The SMS the technician has already opened.
  DateTime? smsOpenedFor;

  Timer? _ticker;

  static const _roleKey = 'role';
  static const _siteKey = 'site';
  static const _languageKey = 'language';
  static const _alarmAskedKey = 'alarm_permission_asked';

  /// Loads the settings (server, saved copy or built-in files), the saved
  /// forecasts, jobs and profile.
  static Future<AppState> load() async {
    final config = await loadAppConfig();
    weatherEndpoint = config.weatherEndpoint;
    final rules = config.toRuleSet();

    final cache = ForecastCache();
    for (final file in ['assets/demo_forecast.json']) {
      try {
        // Decoded here: loadString sends large files to an isolate.
        final bytes = await rootBundle.load(file);
        cache.bundled.addAll(parseBundledForecast(
          utf8.decode(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes)),
          rules.variables,
        ));
      } on Object {
        // The app works without the demo copy; it is only an offline fallback.
      }
    }

    final log = DecisionLog();
    await log.load();
    // The last site the user picked (or the default, first in sites.csv).
    final prefs = await SharedPreferences.getInstance();
    final firstSite = rules.sites[prefs.getString(_siteKey)] ?? rules.sites.values.first;
    final clock = DemoClock();
    await clock.load(firstSite);
    final room = ControlRoom(clock, LocalControlRoomRepository());
    await room.load();
    final alarm = ClimbDownAlarm();
    await alarm.init();

    final state = AppState._(
      rules: rules,
      cache: cache,
      log: log,
      clock: clock,
      room: room,
      alarm: alarm,
      profiles: LocalProfileRepository(),
      jobsRepository: LocalJobsRepository(),
    );
    try {
      state.scenarios = parseScenariosCsv(await rootBundle.loadString('assets/scenarios.csv'));
    } on Object {
      // The app works without the scenario list.
    }
    try {
      state.crews = parseCrewsCsv(await rootBundle.loadString('assets/crews.csv'));
    } on Object {
      state.crews = [for (final c in crewNames) Crew(c, '', null)];
    }
    state.profile = await state.profiles.load();
    state.assigned = await state.jobsRepository.load();
    state.role = prefs.getString(_roleKey) == 'manager' ? Role.manager : Role.technician;
    state.languageChoice = prefs.getString(_languageKey) ?? 'phone';
    state._applyLanguage();

    final today = clock.today;
    state.tech = TechnicianForm(
      siteId: firstSite.id,
      day: today.add(const Duration(days: 1)),
      startMinutes: workStartMinutes,
      taskId: _firstOrPreferred(state.technicianTasks, 'blade_delamination_repair'),
    );
    state.manager = ManagerForm(
      siteId: firstSite.id,
      fromDay: today.add(const Duration(days: 1)),
      taskId: _firstOrPreferred(rules.tasks.values.toList(), 'site_access'),
    );

    room.addListener(state.notifyListeners);
    state.ai.addListener(state.notifyListeners);
    state.assistant.addListener(state.notifyListeners); // chat steps show as they happen
    state.assistant.backend.addListener(state.notifyListeners); // provider or model switched
    unawaited(state.ai.init()); // checks the phone and the model in the background
    clock.addListener(state.notifyListeners);
    log.addListener(state.notifyListeners);
    state._ticker = Timer.periodic(const Duration(seconds: 5), (_) => room.tick());
    return state;
  }

  static String _firstOrPreferred(List<TaskRule> tasks, String preferred) =>
      tasks.any((t) => t.id == preferred) ? preferred : tasks.first.id;

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _ticker?.cancel();
    super.dispose();
  }

  /// Late async work (alarm, voice window) may finish after the app closed.
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  // ---------------------------------------------------------------- Profile

  Future<void> saveProfile(Profile p) async {
    profile = p;
    await profiles.save(p);
    notifyListeners();
  }

  /// 'phone' (follow the phone's language) or a code from [appLanguages].
  String languageChoice = 'phone';

  /// The phone's language when the app supports it, otherwise English.
  static String get phoneLanguage {
    final code = WidgetsBinding.instance.platformDispatcher.locale.languageCode;
    return appLanguages.containsKey(code) ? code : 'en';
  }

  void _applyLanguage() => appLanguage = languageChoice == 'phone' ? phoneLanguage : languageChoice;

  Future<void> setLanguage(String choice) async {
    languageChoice = choice;
    _applyLanguage();
    await (await SharedPreferences.getInstance()).setString(_languageKey, choice);
    await syncAlarm(); // the alarm text is in the new language
    notifyListeners();
  }

  Future<void> setRole(Role r) async {
    role = r;
    assistant.clear(); // each role has its own tools
    notifyListeners();
    (await SharedPreferences.getInstance()).setString(_roleKey, r.name);
  }

  // ------------------------------------------------------------------ Tasks

  /// Tasks a technician sees. Every task if the file has none for them.
  List<TaskRule> get technicianTasks {
    final tasks = [for (final t in rules.tasks.values) if (t.role == Role.technician) t];
    return tasks.isEmpty ? rules.tasks.values.toList() : tasks;
  }

  List<TaskRule> get siteTasks => [for (final t in rules.tasks.values) if (t.role == Role.manager) t];

  Site siteById(String id) => rules.sites[id] ?? rules.sites.values.first;

  void update(void Function() change) {
    change();
    notifyListeners();
  }

  /// Days the pickers offer: today and the next 7 days, inside the site's data.
  /// Switches the site on both forms. Each site's forecast covers different
  /// dates, so the demo clock moves to that site's demo day (unless a task is
  /// running) and the day goes back to tomorrow.
  void changeSite(String id) {
    if (id == tech.siteId && id == manager.siteId) return;
    final site = siteById(id);
    tech.siteId = id;
    manager.siteId = id;
    SharedPreferences.getInstance().then((prefs) => prefs.setString(_siteKey, id));
    if (myActive == null) clock.resetFor(site);
    final tomorrow = clock.today.add(const Duration(days: 1));
    tech.day = site.clampDay(tomorrow);
    manager.fromDay = site.clampDay(tomorrow);
    notifyListeners();
  }

  List<DateTime> pickerDays(Site site) {
    final days = <DateTime>[];
    for (var i = 0; i < 8; i++) {
      final d = clock.today.add(Duration(days: i));
      if (site.clampDay(d) == d) days.add(d);
    }
    return days.isEmpty ? [site.clampDay(clock.today)] : days;
  }

  // ------------------------------------------------------------------ Check

  /// Checks a task on one working day: from [startMinutes] (UTC) on [day]
  /// to the end of working hours. Go: the window fits from the start.
  /// Delay: a later window that day. No-Go: none that day.
  /// A whole-period task (site access) checks all working hours: Go or No-Go.
  Future<CheckResult> runCheck({
    required Site site,
    required TaskRule task,
    required DateTime day,
    required int startMinutes,
    Duration? required,
    String? assignedJobId,
  }) async {
    final periodEnd = siteTimeToUtc(day, workEndMinutes);
    final plannedStart = task.window == null
        ? siteTimeToUtc(day, workStartMinutes)
        : siteTimeToUtc(day, startMinutes.clamp(workStartMinutes, workEndMinutes));
    final need = task.window ?? required ?? periodEnd.difference(plannedStart);
    final snapshot = await loadForecast(
      site: site,
      // A few hours before the start too, for the forecast-drift note.
      from: plannedStart.subtract(site.warnAround),
      to: periodEnd,
      variables: rules.variables,
      cache: cache,
    );
    final a = checkTask(
      rows: snapshot.rows,
      task: task,
      site: site,
      plannedStart: plannedStart,
      required: need,
      periodEnd: periodEnd,
    );
    lastSnapshot = snapshot;
    await log.add(LogEntry.fromAssessment(a, snapshot, rules.fingerprint));
    notifyListeners();
    return CheckResult(a, snapshot, assignedJobId: assignedJobId);
  }

  /// After a No-Go: the first of the next 5 days where the task fits,
  /// checked from the same start time. Null when none does (or there is no
  /// forecast for those days).
  Future<CheckResult?> findNextSafeDay(CheckResult r) async {
    final a = r.assessment;
    final startMinutes = siteMinutes(a.plannedStart);
    var day = siteDay(a.plannedStart);
    for (var i = 0; i < lookAheadOptions.last; i++) {
      day = day.add(const Duration(days: 1));
      if (day.isAfter(a.site.pickerLast)) break;
      try {
        final next = await runCheck(site: a.site, task: a.task, day: day, startMinutes: startMinutes, required: a.required);
        if (next.assessment.decision != Decision.noGo) return next;
      } on Object {
        break; // No forecast for that day: stop looking.
      }
    }
    return null;
  }

  Future<CheckResult> checkTechnicianForm() => runCheck(
        site: siteById(tech.siteId),
        task: rules.tasks[tech.taskId]!,
        day: tech.day,
        startMinutes: tech.startMinutes,
      );

  // ------------------------------------------------------------ Active task

  /// This phone's task in progress.
  CheckIn? get myActive => profile == null ? null : room.activeFor(profile!.crew);

  Future<void> startTask(CheckResult r) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_alarmAskedKey) != true) {
      await alarm.requestPermissions();
      await prefs.setBool(_alarmAskedKey, true);
    }
    final p = profile ?? Profile.demo;
    await room.checkIn(r.assessment, r.snapshot,
        crew: p.crew, descent: p.descent, assignedJobId: r.assignedJobId);
    final job = _assignedById(r.assignedJobId);
    if (job != null) {
      job.status = AssignedStatus.planned;
      await jobsRepository.save(assigned);
    }
    await syncAlarm();
  }

  /// Puts the phone's alarm in line with the task: ring at the climb-down
  /// time, ring now for an unconfirmed alert, or one reminder after "OK".
  Future<void> syncAlarm() async {
    final c = myActive;
    if (c == null) {
      await alarm.cancel();
      return;
    }
    final body = t('Be down by {time}. {task} at {site}.', {'time': formatClock(c.phoneDownBy), 'task': t(c.taskLabel), 'site': c.siteLabel});
    if (c.alertConfirmedAt != null) {
      await alarm.cancel();
      await alarm.scheduleReminder(
        at: c.phoneDownBy.subtract(const Duration(minutes: 5)),
        demoNow: clock.now,
        body: body,
      );
    } else if (c.alertRinging) {
      await alarm.scheduleAlarm(alarmAt: clock.now.add(const Duration(seconds: 2)), demoNow: clock.now, body: body);
    } else {
      await alarm.scheduleAlarm(alarmAt: c.climbDownAt, demoNow: clock.now, body: body);
    }
  }

  Future<void> confirmAlert() async {
    final c = myActive;
    if (c == null) return;
    await room.confirmAlert(c.id);
    await syncAlarm();
  }

  /// Undo right after "Start task" (10 s): no task, no alarm.
  Future<void> undoStart() async {
    final c = myActive;
    if (c == null) return;
    await room.cancelCheckIn(c.id);
    await syncAlarm();
    notifyListeners();
  }

  /// A spoken "help", "stuck"…: escalates at once.
  Future<void> reportProblem(String said) async {
    final c = myActive;
    if (c == null) return;
    await room.reportProblem(c.id, said);
  }

  /// "Can I have 10 more minutes?": the engine looks at the forecast after
  /// "be down by". The answer never moves "be down by"; it counts as confirm.
  Future<bool> askMoreTime(int? minutes) async {
    final c = myActive;
    if (c == null) return false;
    final task = rules.tasks[c.taskId];
    final extra = Duration(minutes: minutes ?? 15);
    final saved = await cache.findCovering(c.siteId, alignToStep(c.phoneDownBy), c.phoneDownBy.add(extra), rules.variables);
    final holds = task != null &&
        saved != null &&
        checkPeriod(saved.rows, task, c.phoneDownBy, c.phoneDownBy.add(extra)).every((s) => s.ok);
    await room.moreTimeAsked(c.id, minutes, weatherHolds: holds);
    await syncAlarm();
    return holds;
  }

  /// Demo: jump the clock to the climb-down time of the active task.
  Future<void> fireClimbDownNow() async {
    final c = myActive;
    if (c == null) return;
    final wait = c.climbDownAt.difference(clock.now);
    await advanceClock(wait.isNegative ? Duration.zero : wait);
    await syncAlarm();
  }

  Future<void> replySmsOk() async {
    final c = myActive;
    if (c == null) return;
    await room.replySms(c.id);
    await syncAlarm();
  }

  Future<void> finishTask() async {
    final c = myActive;
    if (c == null) return;
    finished = await room.checkOut(c.id);
    final job = _assignedById(c.assignedJobId);
    if (job != null) {
      job.status = AssignedStatus.done;
      job.doneAt = clock.now;
      await jobsRepository.save(assigned);
    }
    await alarm.cancel();
    notifyListeners();
  }

  void closeFinished() {
    finished = null;
    notifyListeners();
  }

  void openedSms(DateTime sentAt) {
    smsOpenedFor = sentAt;
    notifyListeners();
  }

  // ----------------------------------------------------------------- Manager

  Future<WeekResult> findBestDays() => checkDays(
        site: siteById(manager.siteId),
        task: rules.tasks[manager.taskId]!,
        fromDay: manager.fromDay,
        days: manager.lookAheadDays,
      );

  /// One row per day, each day checked within working hours.
  Future<WeekResult> checkDays({
    required Site site,
    required TaskRule task,
    required DateTime fromDay,
    required int days,
  }) async {
    final dayList = [for (var i = 0; i < days; i++) fromDay.add(Duration(days: i))];
    final snapshot = await loadForecast(
      site: site,
      from: siteTimeToUtc(dayList.first, workStartMinutes),
      to: siteTimeToUtc(dayList.last, workEndMinutes),
      variables: rules.variables,
      cache: cache,
    );
    lastSnapshot = snapshot;
    final results = [for (final d in dayList) DayResult(d, assessDay(snapshot, site, task, d))];
    notifyListeners();
    return WeekResult(site, task, results, snapshot);
  }

  /// One day within working hours. Go when a full window starts at the start
  /// of working hours, Delay when it starts later that day, else No-Go. A
  /// whole-period task needs the whole working period: Go or No-Go only.
  Assessment? assessDay(ForecastSnapshot snapshot, Site site, TaskRule task, DateTime day) {
    final start = siteTimeToUtc(day, workStartMinutes);
    final end = siteTimeToUtc(day, workEndMinutes);
    final hasData = snapshot.rows.any((r) => !r.time.isBefore(start) && r.time.isBefore(end));
    if (!hasData || !end.isAfter(start)) return null;
    return checkTask(
      rows: snapshot.rows,
      task: task,
      site: site,
      plannedStart: start,
      required: task.window ?? end.difference(start),
      periodEnd: end,
    );
  }

  /// Crews already busy at a time that overlaps [slot].
  String? crewBusy(String crew, TimeSlot slot) {
    for (final j in assigned) {
      if (j.crew == crew && j.status != AssignedStatus.done && TimeSlot(j.start, j.end).overlaps(slot)) {
        return 'Busy until ${formatClock(j.end)}';
      }
    }
    for (final c in room.active) {
      if (c.crew == crew && TimeSlot(c.workStart, c.mustBeDownBy).overlaps(slot)) {
        return 'Busy until ${formatClock(c.mustBeDownBy)}';
      }
    }
    return null;
  }

  Future<void> assign(Assessment a, String crew) async {
    final slot = a.workSlot!;
    assigned.add(AssignedJob(
      id: 'a${clock.now.millisecondsSinceEpoch}',
      crew: crew,
      siteId: a.site.id,
      siteLabel: a.site.label,
      taskId: a.task.id,
      taskLabel: a.task.name,
      start: slot.start,
      end: slot.end,
      from: '${siteManagerOf(profile).name}, site manager',
      assignedAt: clock.now,
    ));
    await jobsRepository.save(assigned);
    notifyListeners();
  }

  // ----------------------------------------------------------------- My jobs

  AssignedJob? _assignedById(String? id) {
    for (final j in assigned) {
      if (j.id == id) return j;
    }
    return null;
  }

  List<AssignedJob> get myJobs => [for (final j in assigned) if (j.crew == profile?.crew) j];

  int get newJobCount => myJobs.where((j) => j.status == AssignedStatus.isNew).length;

  /// Opens a job: clears "New", fills the Plan form and checks it.
  Future<CheckResult> checkJob(AssignedJob job) async {
    if (job.status == AssignedStatus.isNew) job.status = AssignedStatus.planned;
    await jobsRepository.save(assigned);
    final task = rules.tasks[job.taskId]!;
    final day = siteDay(job.start);
    tech
      ..siteId = job.siteId
      ..day = day
      ..startMinutes = siteMinutes(job.start);
    if (task.role == Role.technician) tech.taskId = task.id;
    notifyListeners();
    return runCheck(
      site: siteById(job.siteId),
      task: task,
      day: day,
      startMinutes: siteMinutes(job.start),
      required: job.needs,
      assignedJobId: job.id,
    );
  }

  /// Tasks this crew finished that did not come from the manager.
  List<CheckIn> get myFinishedChecks => [
        for (final c in room.checkIns)
          if (!c.active && !c.simulated && c.crew == profile?.crew && c.assignedJobId == null) c,
      ];

  // --------------------------------------------------------------- Scenarios

  /// Fills the Plan form for [s]: its role, site, task and date, with the
  /// demo clock at 06:00 UTC on date_ini. The screen then runs the check.
  Future<void> applyScenario(Scenario s) async {
    final site = siteById(s.siteId);
    clock.jumpTo(siteTimeToUtc(s.dateIni, 6 * 60));
    tech.siteId = site.id;
    manager.siteId = site.id;
    if (s.role == Role.technician) {
      tech
        ..taskId = s.taskId
        ..day = s.dateIni
        ..startMinutes = workStartMinutes;
    } else {
      manager
        ..taskId = s.taskId
        ..fromDay = s.dateIni
        ..lookAheadDays = s.days;
    }
    await setRole(s.role);
  }

  /// Runs every scenario without changing the forms: one row per assessed day.
  Future<List<ScenarioRow>> runAllScenarios() async {
    final rows = <ScenarioRow>[];
    for (final s in scenarios) {
      final task = rules.tasks[s.taskId];
      final site = rules.sites[s.siteId];
      if (task == null || site == null) {
        rows.add(ScenarioRow(s, s.dateIni, null, error: 'Unknown task or site'));
        continue;
      }
      try {
        if (s.role == Role.technician) {
          final r = await runCheck(site: site, task: task, day: s.dateIni, startMinutes: workStartMinutes);
          rows.add(ScenarioRow(s, s.dateIni, r.assessment));
        } else {
          final week = await checkDays(site: site, task: task, fromDay: s.dateIni, days: s.days);
          for (final d in week.days) {
            rows.add(ScenarioRow(s, d.day, d.assessment));
          }
        }
      } on Object catch (e) {
        rows.add(ScenarioRow(s, s.dateIni, null, error: '$e'));
      }
    }
    return rows;
  }

  // ------------------------------------------------------------ Week planner

  /// Jobs the manager wants scheduled this week.
  List<WeekJob> weekJobs = [];

  /// First day the week planner plans (date-only, UTC).
  DateTime? weekFromDay;

  /// The last schedule, and the forecast per site behind it.
  WeekPlan? weekPlan;
  Map<String, ForecastSnapshot> weekForecasts = {};

  DateTime get weekFrom => weekFromDay ?? clock.today.add(const Duration(days: 1));

  /// Tasks the planner can place: every task except site access, which is
  /// a daily banner.
  List<TaskRule> get plannableTasks => [for (final t in rules.tasks.values) if (t.id != siteAccessTaskId) t];

  int _jobCounter = 0;

  /// Days a crew is not available this week (crew name → days), e.g. from the assistant.
  Map<String, Set<DateTime>> crewOff = {};

  void setCrewOff(String crew, DateTime day) {
    crewOff.putIfAbsent(crew, () => {}).add(day);
    notifyListeners();
  }

  void addWeekJob(TaskRule task, Site site, {DateTime? earliest, DateTime? deadline}) {
    weekJobs.add(WeekJob(
      id: 'w${_jobCounter++}',
      task: task,
      site: site,
      earliest: earliest,
      deadline: deadline,
    ));
    notifyListeners();
  }

  void removeWeekJob(WeekJob job) {
    weekJobs.remove(job);
    notifyListeners();
  }

  /// Sites with forecast data for all [plannerDays] days from [from]: inside
  /// the organisers' date range (sites.csv) or in the bundled copy.
  List<Site> sitesWithForecast(DateTime from) {
    final last = from.add(const Duration(days: plannerDays - 1));
    final start = siteTimeToUtc(from, workStartMinutes), end = siteTimeToUtc(last, workEndMinutes);
    return [
      for (final s in rules.sites.values)
        if ((s.firstDay != null && s.lastDay != null && !from.isBefore(s.firstDay!) && !last.isAfter(s.lastDay!)) ||
            cache.bundled.any((b) => b.covers(s.id, start, end, rules.variables)))
          s,
    ];
  }

  void setWeekFrom(DateTime day) {
    weekFromDay = day;
    notifyListeners();
  }

  /// Fetches each site's forecast for the week (saved or bundled copies
  /// offline) and runs the scheduler.
  Future<WeekPlan> makeSchedule() async {
    final from = weekFrom;
    final last = from.add(const Duration(days: plannerDays - 1));
    weekForecasts = {};
    for (final site in {for (final j in weekJobs) j.site}) {
      try {
        weekForecasts[site.id] = await loadForecast(
          site: site,
          from: siteTimeToUtc(from, workStartMinutes),
          to: siteTimeToUtc(last, workEndMinutes),
          variables: rules.variables,
          cache: cache,
        );
      } on Object {
        // No forecast for this site: its jobs are listed as not scheduled.
      }
    }
    weekPlan = planWeek(
      jobs: weekJobs,
      crews: crews,
      rowsBySite: {for (final e in weekForecasts.entries) e.key: e.value.rows},
      fromDay: from,
      siteAccess: rules.tasks[siteAccessTaskId],
      crewOff: crewOff,
    );
    notifyListeners();
    return weekPlan!;
  }

  /// The check behind one scheduled block, for the result screen.
  CheckResult? resultFor(PlacedJob p) {
    final snapshot = weekForecasts[p.job.site.id];
    if (snapshot == null) return null;
    final a = checkTask(
      rows: snapshot.rows,
      task: p.job.task,
      site: p.job.site,
      plannedStart: p.slot.start,
      required: p.job.length,
      periodEnd: siteTimeToUtc(p.day, workEndMinutes),
    );
    return CheckResult(a, snapshot);
  }

  /// Crews with the skill that are free for [p]'s slot (travel time included).
  List<String> freeCrewsFor(PlacedJob p) {
    final plan = weekPlan;
    if (plan == null) return const [];
    return [
      for (final c in crews)
        if (c.name != p.crew &&
            c.canDo(p.job.task.id) &&
            !plan.placed.any((o) {
              if (o == p || o.crew != c.name) return false;
              final gap = o.job.site.id == p.job.site.id ? Duration.zero : travelBetweenSites;
              return TimeSlot(o.slot.start.subtract(gap), o.slot.end.add(gap)).overlaps(p.slot);
            }))
          c.name,
    ];
  }

  void changeCrew(PlacedJob p, String crew) {
    final plan = weekPlan;
    if (plan == null) return;
    final i = plan.placed.indexOf(p);
    if (i >= 0) plan.placed[i] = PlacedJob(p.job, crew, p.slot);
    notifyListeners();
  }

  void removePlaced(PlacedJob p) {
    weekPlan?.placed.remove(p);
    weekJobs.remove(p.job);
    notifyListeners();
  }

  /// Gives every scheduled block to its crew: it shows in their My jobs.
  Future<int> assignAll() async {
    final plan = weekPlan;
    if (plan == null) return 0;
    for (final p in plan.placed) {
      assigned.add(AssignedJob(
        id: 'p${clock.now.millisecondsSinceEpoch}-${p.job.id}',
        crew: p.crew,
        siteId: p.job.site.id,
        siteLabel: p.job.site.label,
        taskId: p.job.task.id,
        taskLabel: p.job.task.name,
        start: p.slot.start,
        end: p.slot.end,
        from: '${siteManagerOf(profile).name}, site manager',
        assignedAt: clock.now,
      ));
    }
    await jobsRepository.save(assigned);
    notifyListeners();
    return plan.placed.length;
  }

  /// Demo: the six example jobs, in the week the bundled forecast covers.
  void seedWeekJobs() {
    weekJobs = [];
    weekPlan = null;
    weekFromDay = plannerDemoWeek;
    for (final (task, site) in [
      ('blade_replacement', 'natenstedt'),
      ('crane_operation', 'suderdeich'),
      ('major_corrective_maintenance', 'suderdeich'),
      ('blade_delamination_repair', 'schonwohld'),
      ('tower_inspection', 'leiferde'),
      ('tower_inspection', 'leiferde'),
    ]) {
      final t = rules.tasks[task], s = rules.sites[site];
      if (t != null && s != null) addWeekJob(t, s);
    }
    notifyListeners();
  }

  // -------------------------------------------------------------------- Demo

  Future<void> advanceClock(Duration d) async {
    await room.advanceClock(d);
    await syncAlarm();
  }

  Future<void> resetClock() async {
    clock.resetFor(siteById(tech.siteId));
    tech.day = clock.today.add(const Duration(days: 1));
    manager.fromDay = clock.today.add(const Duration(days: 1));
    room.tick();
    await syncAlarm();
    notifyListeners();
  }

  /// Testing: sets the app's "now" to [utc]; the clock runs on from there.
  /// [siteId] also switches the Plan forms to that site. The forms move to
  /// the next working day (today before the end of working hours), the
  /// alarm and crews follow, and the assistant chat starts again so it does
  /// not mix up old and new dates.
  Future<void> setClock(DateTime utc, {String? siteId}) async {
    clock.jumpTo(utc);
    if (siteId != null && rules.sites.containsKey(siteId)) {
      tech.siteId = siteId;
      manager.siteId = siteId;
      (await SharedPreferences.getInstance()).setString(_siteKey, siteId);
    }
    final site = siteById(tech.siteId);
    final day = siteMinutes(clock.now) < workEndMinutes ? clock.today : clock.today.add(const Duration(days: 1));
    tech.day = site.clampDay(day);
    manager.fromDay = site.clampDay(day);
    assistant.clear();
    room.tick();
    await syncAlarm();
    notifyListeners();
  }

  Future<void> setPhoneData(bool on) async {
    await room.setPhoneOnline(on);
    await syncAlarm();
  }

  /// The labelled synthetic storm: lightning 35 % and gusts +5 m/s for two
  /// hours, from 40 minutes after the demo clock.
  Future<String> simulateForecastRun() async {
    final now = room.now;
    final stormFrom = alignToStep(now.add(simulatedStormDelay));
    final rowsBySite = <String, List<WeatherRow>>{};
    for (final c in room.active) {
      if (c.simulated || rowsBySite.containsKey(c.siteId)) continue;
      final saved = await cache.findCovering(
        c.siteId,
        alignToStep(now),
        c.mustBeDownBy.add(const Duration(hours: 1)),
        rules.tasks[c.taskId]?.variables ?? rules.variables, // the task's own, like the check
      );
      if (saved != null) rowsBySite[c.siteId] = addSyntheticStorm(saved.rows, stormFrom);
    }
    final result = await room.applyForecastRun(
      rowsFor: (c) => rowsBySite[c.siteId],
      taskFor: (c) => rules.tasks[c.taskId],
    );
    await syncAlarm();
    return 'Synthetic storm from ${formatClock(stormFrom)}. '
        '${result.worse} of ${result.checked} active task(s) affected.';
  }

  /// Example jobs for My jobs and the Crews tab, labelled as simulated.
  Future<void> seedDemoJobs() async {
    final p = profile ?? Profile.demo;
    final site = siteById(tech.siteId);
    final today = clock.today;
    DateTime next(int weekday, {DateTime? after}) {
      var d = (after ?? today).add(const Duration(days: 1));
      while (d.weekday != weekday) {
        d = d.add(const Duration(days: 1));
      }
      return d;
    }

    AssignedJob job(String taskId, DateTime day, int startMin, Duration length, AssignedStatus status,
        {DateTime? doneAt}) {
      final task = rules.tasks[taskId] ?? rules.tasks.values.first;
      final start = siteTimeToUtc(day, startMin);
      return AssignedJob(
        id: 'demo-$taskId-${day.millisecondsSinceEpoch}',
        crew: p.crew,
        siteId: site.id,
        siteLabel: site.label,
        taskId: task.id,
        taskLabel: task.name,
        start: start,
        end: start.add(task.window ?? length),
        from: '${siteManagerOf(profile).name}, site manager',
        assignedAt: siteTimeToUtc(today, 7 * 60 + 40),
        status: status,
        doneAt: doneAt,
        simulated: true,
      );
    }

    final thursday = next(DateTime.thursday);
    assigned.removeWhere((j) => j.simulated);
    assigned.addAll([
      job('blade_replacement', thursday, 8 * 60, const Duration(hours: 5), AssignedStatus.isNew),
      job('tower_inspection', next(DateTime.friday, after: thursday), 10 * 60, const Duration(hours: 2),
          AssignedStatus.planned),
      job('blade_delamination_repair', today, 7 * 60 + 40, const Duration(hours: 3), AssignedStatus.done,
          doneAt: siteTimeToUtc(today, 10 * 60 + 52)),
      job('tower_inspection', today.subtract(const Duration(days: 1)), 12 * 60, const Duration(hours: 2),
          AssignedStatus.done,
          doneAt: siteTimeToUtc(today.subtract(const Duration(days: 1)), 14 * 60 + 5)),
    ]);
    await jobsRepository.save(assigned);
    await room.seedOtherCrews(site, rules.tasks);
    notifyListeners();
  }

  /// Clears jobs, check-ins and alerts.
  Future<void> resetDemoData() async {
    assigned = [];
    await jobsRepository.save(assigned);
    await room.reset();
    finished = null;
    smsOpenedFor = null;
    await alarm.cancel();
    notifyListeners();
  }
}
