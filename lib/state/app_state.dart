import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/engine.dart';
import '../core/format.dart';
import '../core/rules.dart';
import '../core/weather.dart';
import '../data/alarms.dart';
import '../data/control_room.dart';
import '../data/decision_log.dart';
import '../data/demo_clock.dart';
import '../data/people.dart';
import '../data/repositories.dart';
import '../data/server_config.dart';

/// The technician's Plan form.
class TechnicianForm {
  String siteId;
  DateTime day;
  int startMinutes;
  String taskId;

  TechnicianForm({required this.siteId, required this.day, required this.startMinutes, required this.taskId});
}

/// The manager's Plan form.
class ManagerForm {
  String siteId;
  DateTime fromDay;
  int lookAheadDays;
  int workStartMinutes;
  int workEndMinutes;
  String taskId;

  ManagerForm({
    required this.siteId,
    required this.fromDay,
    required this.taskId,
    this.lookAheadDays = 7,
    this.workStartMinutes = 7 * 60,
    this.workEndMinutes = 17 * 60,
  });
}

/// A finished check, ready for the result screen.
class CheckResult {
  final Assessment assessment;
  final ForecastSnapshot snapshot;

  /// Set when the check was for a job from the manager.
  final String? assignedJobId;

  /// Yellow warning: the first step near the planned work where a limit is
  /// exceeded (see [yellowWarningStep]). Null when there is none.
  final StepCheck? warning;

  /// With a [warning]: the earliest safe slot in the following 7 days.
  final TimeSlot? suggestedSlot;

  /// With a [warning]: why the 7-day search could not run.
  final String? suggestionError;

  const CheckResult(
    this.assessment,
    this.snapshot, {
    this.assignedJobId,
    this.warning,
    this.suggestedSlot,
    this.suggestionError,
  });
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

  /// The role of this phone's user, chosen at setup. Only the debug switch
  /// in Settings changes it.
  Role get role => profile?.role ?? Role.technician;
  List<AssignedJob> assigned = [];
  late TechnicianForm tech;
  late ManagerForm manager;

  /// The forecast copy behind the last check, for the "Forecast updated" line.
  ForecastSnapshot? lastSnapshot;

  /// The task just finished, shown on the "Task finished" screen.
  CheckIn? finished;

  /// The SMS the technician has already opened.
  DateTime? smsOpenedFor;

  Timer? _ticker;

  static const _siteKey = 'site';
  static const _alarmAskedKey = 'alarm_permission_asked';

  /// Loads the settings (server, saved copy or built-in files), the saved
  /// forecasts, jobs and profile.
  static Future<AppState> load() async {
    final config = await loadAppConfig();
    weatherEndpoint = config.weatherEndpoint;
    final rules = config.toRuleSet();

    final cache = ForecastCache();
    for (final file in ['assets/demo_forecast.json', 'assets/fake_forecast.json']) {
      try {
        // Decoded here: loadString sends large files to an isolate.
        final bytes = await rootBundle.load(file);
        cache.bundled.add(parseBundledForecast(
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
    final usable = useWeatherApi
        ? rules.sites
        : {for (final e in rules.sites.entries) if (cache.syntheticFor(e.key) != null) e.key: e.value};
    final firstSite = usable[prefs.getString(_siteKey)] ?? (usable.isEmpty ? rules.sites.values.first : usable.values.first);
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
    state.profile = await state.profiles.load();
    state.assigned = await state.jobsRepository.load();

    final today = clock.today;
    state.tech = TechnicianForm(
      siteId: firstSite.id,
      day: today.add(const Duration(days: 1)),
      startMinutes: 8 * 60,
      taskId: _firstOrPreferred(state.technicianTasks, 'blade_delamination_repair'),
    );
    state.manager = ManagerForm(
      siteId: firstSite.id,
      fromDay: today.add(const Duration(days: 1)),
      taskId: _firstOrPreferred(rules.tasks.values.toList(), 'site_access'),
    );

    room.addListener(state.notifyListeners);
    clock.addListener(state.notifyListeners);
    log.addListener(state.notifyListeners);
    state._ticker = Timer.periodic(const Duration(seconds: 5), (_) => room.tick());
    return state;
  }

  static String _firstOrPreferred(List<TaskRule> tasks, String preferred) =>
      tasks.any((t) => t.id == preferred) ? preferred : tasks.first.id;

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  // ---------------------------------------------------------------- Profile

  Future<void> saveProfile(Profile p) async {
    profile = p;
    await profiles.save(p);
    notifyListeners();
  }

  /// Debug only (Settings): shows the other role's screens.
  Future<void> switchRole() async {
    final p = profile;
    if (p == null) return;
    await saveProfile(p.copyWith(role: p.role == Role.manager ? Role.technician : Role.manager));
  }

  /// The profile before the last "Restart setup", to fill the form again.
  Profile? previousProfile;

  /// Debug only (Settings): forgets the profile, so setup starts again.
  /// Jobs, check-ins and the decision log are kept.
  Future<void> restartSetup() async {
    previousProfile = profile;
    profile = null;
    await profiles.clear();
    notifyListeners();
  }

  // ------------------------------------------------------------------ Tasks

  /// Tasks a technician sees. Every task if the file has none for them.
  List<TaskRule> get technicianTasks {
    final tasks = [for (final t in rules.tasks.values) if (t.role == Role.technician) t];
    return tasks.isEmpty ? rules.tasks.values.toList() : tasks;
  }

  List<TaskRule> get siteTasks => [for (final t in rules.tasks.values) if (t.role == Role.manager) t];

  /// Sites the pickers offer. While the weather API is off, only sites with
  /// synthetic data (the fake test site).
  List<Site> get availableSites {
    if (useWeatherApi) return rules.sites.values.toList();
    final fake = [for (final s in rules.sites.values) if (cache.syntheticFor(s.id) != null) s];
    return fake.isEmpty ? rules.sites.values.toList() : fake;
  }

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

  /// Checks a task for the next 24 hours from [start] (local minutes on [day]).
  Future<CheckResult> runCheck({
    required Site site,
    required TaskRule task,
    required DateTime day,
    required int startMinutes,
    Duration? required,
    String? assignedJobId,
  }) async {
    final plannedStart = siteTimeToUtc(day, startMinutes);
    final need = task.window ?? required ?? const Duration(hours: 8);
    var periodEnd = plannedStart.add(const Duration(hours: 24));
    if (periodEnd.isBefore(plannedStart.add(need))) periodEnd = plannedStart.add(need);
    final now = clock.now;
    final snapshot = await _loadWithWarningMargins(site, plannedStart, periodEnd, need);
    final a = checkTask(
      rows: snapshot.rows,
      task: task,
      site: site,
      plannedStart: plannedStart,
      required: need,
      periodEnd: periodEnd,
    );
    final warning = yellowWarningStep(
      rows: snapshot.rows,
      task: task,
      plannedStart: a.plannedStart,
      required: need,
      now: now,
    );
    TimeSlot? suggested;
    String? suggestionError;
    if (warning != null) {
      // Search the following 7 local days for a safe start.
      final from = siteTimeToUtc(day.add(const Duration(days: 1)), 0);
      final to = siteTimeToUtc(day.add(const Duration(days: 8)), 0);
      try {
        final later = await loadForecast(
          site: site,
          from: from,
          to: to,
          variables: rules.variables,
          cache: cache,
        );
        suggested = rescheduleSlot(rows: later.rows, task: task, from: from, to: to, required: need, now: now);
      } on Object catch (e) {
        suggestionError = e.toString();
      }
    }
    lastSnapshot = snapshot;
    await log.add(LogEntry.fromAssessment(a, snapshot, rules.fingerprint));
    notifyListeners();
    return CheckResult(
      a,
      snapshot,
      assignedJobId: assignedJobId,
      warning: warning,
      suggestedSlot: suggested,
      suggestionError: suggestionError,
    );
  }

  /// The forecast for [plannedStart, periodEnd], widened by the yellow-warning
  /// margin on both sides. Offline without a saved copy of the wider range,
  /// a copy of the plain period is used, so the margins never break a check.
  Future<ForecastSnapshot> _loadWithWarningMargins(
    Site site,
    DateTime plannedStart,
    DateTime periodEnd,
    Duration need,
  ) async {
    final marginEnd = plannedStart.add(need).add(yellowWarningMargin);
    try {
      return await loadForecast(
        site: site,
        from: plannedStart.subtract(yellowWarningMargin),
        to: marginEnd.isAfter(periodEnd) ? marginEnd : periodEnd,
        variables: rules.variables,
        cache: cache,
      );
    } on NoForecastData {
      rethrow;
    } on Object {
      final cached = await cache.findCovering(site.id, plannedStart, periodEnd, rules.variables);
      if (cached == null) rethrow;
      return cached;
    }
  }

  /// Moves the technician's form to [slot] and checks it again.
  Future<CheckResult> useSuggestedSlot(TimeSlot slot) {
    tech
      ..day = siteDay(slot.start)
      ..startMinutes = siteMinutes(slot.start);
    notifyListeners();
    return checkTechnicianForm();
  }

  /// Working hours the next-safe-day search looks in (local time). The
  /// 7-day rescheduleSlot search does not avoid nights; this one does.
  static const _searchFrom = 7 * 60;
  static const _searchUntil = 19 * 60;

  /// The first slot after [tech]'s day, within working hours, where the task
  /// fits under the same limits that decide the verdict. Only days the start
  /// picker offers. Null when none.
  Future<TimeSlot?> findNextSafeSlot() async {
    final site = siteById(tech.siteId);
    final task = rules.tasks[tech.taskId]!;
    final need = task.window ?? const Duration(hours: 8);
    final days = [for (final d in pickerDays(site)) if (d.isAfter(tech.day)) d];
    if (days.isEmpty) return null;
    final snapshot = await loadForecast(
      site: site,
      from: siteTimeToUtc(days.first, _searchFrom),
      to: siteTimeToUtc(days.last, _searchUntil),
      variables: rules.variables,
      cache: cache,
    );
    final ok = suitableStepTimes(snapshot.rows, task.organiserRule);
    for (final day in days) {
      final slot = earliestSlot(
        okTimes: ok,
        from: siteTimeToUtc(day, _searchFrom),
        to: siteTimeToUtc(day, _searchUntil),
        required: need,
      );
      if (slot != null) return slot;
    }
    return null;
  }

  /// The site manager from setup (name, or a fallback label).
  String get managerName {
    final p = profile;
    return p == null || p.managerName.isEmpty ? 'your site manager' : p.managerName;
  }

  /// Simulated SMS to the site manager that [a] cannot be done as planned.
  /// One SMS segment (160 characters at most).
  Future<String> tellManager(Assessment a) async {
    final who = profile?.name ?? 'Technician';
    final when = '${formatDay(a.plannedStart)} ${formatClock(a.plannedStart)}';
    var text = 'WeDriGo: $who cannot do ${a.task.label} at ${a.site.label}, $when. '
        'No safe ${formatDuration(a.required)} window in the next 24 h.';
    if (text.length > 160) {
      text = 'WeDriGo: $who cannot do ${a.task.label}, $when. No safe window in 24 h.';
    }
    if (text.length > 160) text = text.substring(0, 160);
    await room.sendSms(managerName, text);
    return text;
  }

  Future<CheckResult> checkTechnicianForm() => runCheck(
        site: siteById(tech.siteId),
        task: rules.tasks[tech.taskId]!,
        day: tech.day,
        startMinutes: tech.startMinutes,
      );

  // ------------------------------------------------------------ Active task

  /// This phone's task in progress.
  CheckIn? get myActive => profile == null ? null : room.activeFor(profile!.name);

  Future<void> startTask(CheckResult r) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_alarmAskedKey) != true) {
      await alarm.requestPermissions();
      await prefs.setBool(_alarmAskedKey, true);
    }
    final p = profile ?? Profile.demo;
    await room.checkIn(r.assessment, r.snapshot,
        technician: p.name, descent: r.assessment.task.getDown, assignedJobId: r.assignedJobId);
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
    final body = 'Be down by ${formatClock(c.phoneDownBy)}. ${c.taskLabel} at ${c.siteLabel}.';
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

  Future<WeekResult> findBestDays() async {
    final site = siteById(manager.siteId);
    final task = rules.tasks[manager.taskId]!;
    final days = [
      for (var i = 0; i < manager.lookAheadDays; i++) manager.fromDay.add(Duration(days: i)),
    ];
    final snapshot = await loadForecast(
      site: site,
      from: siteTimeToUtc(days.first, manager.workStartMinutes),
      to: siteTimeToUtc(days.last, manager.workEndMinutes),
      variables: rules.variables,
      cache: cache,
    );
    lastSnapshot = snapshot;
    final results = [for (final d in days) DayResult(d, assessDay(snapshot, site, task, d))];
    notifyListeners();
    return WeekResult(site, task, results, snapshot);
  }

  /// One day within working hours. Go when a full window starts at the start
  /// of working hours, Delay when it starts later that day, else No-Go. A
  /// whole-period task needs the whole working period: Go or No-Go only.
  Assessment? assessDay(ForecastSnapshot snapshot, Site site, TaskRule task, DateTime day) {
    final start = siteTimeToUtc(day, manager.workStartMinutes);
    final end = siteTimeToUtc(day, manager.workEndMinutes);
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

  /// Why [person] is busy at a time that overlaps [slot], or null.
  String? busyReason(String person, TimeSlot slot) {
    for (final j in assigned) {
      if (j.assignee == person && j.status != AssignedStatus.done && TimeSlot(j.start, j.end).overlaps(slot)) {
        return 'Busy until ${formatClock(j.end)}';
      }
    }
    for (final c in room.active) {
      if (c.technician == person && TimeSlot(c.workStart, c.mustBeDownBy).overlaps(slot)) {
        return 'Busy until ${formatClock(c.mustBeDownBy)}';
      }
    }
    return null;
  }

  /// Gives the day's work slot of [a] to [person].
  Future<void> assign(Assessment a, String person) async {
    final slot = a.workSlot!;
    assigned.add(AssignedJob(
      id: 'a${clock.now.millisecondsSinceEpoch}',
      assignee: person,
      siteId: a.site.id,
      siteLabel: a.site.label,
      taskId: a.task.id,
      taskLabel: a.task.label,
      start: slot.start,
      end: slot.end,
      from: '${profile?.name ?? 'Your'}, site manager',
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

  List<AssignedJob> get myJobs => [for (final j in assigned) if (j.assignee == profile?.name) j];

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

  /// Tasks this technician finished that did not come from the manager.
  List<CheckIn> get myFinishedChecks => [
        for (final c in room.checkIns)
          if (!c.active && !c.simulated && c.technician == profile?.name && c.assignedJobId == null) c,
      ];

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
        rules.variables,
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

  /// Example jobs for My jobs and the Technicians tab, labelled as simulated.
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
        assignee: p.name,
        siteId: site.id,
        siteLabel: site.label,
        taskId: task.id,
        taskLabel: task.label,
        start: start,
        end: start.add(task.window ?? length),
        from: '${p.managerName.isEmpty ? demoManagers.first.name : p.managerName}, site manager',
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
    await room.seedOtherTechnicians(site, rules.tasks);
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
