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

  /// True when the nearby weather check (4 h buffer) was applied.
  final bool nearbyCheck;

  /// Why the nearby weather check was switched off, when it was.
  final String? notice;

  const WeekResult(
    this.site,
    this.task,
    this.days,
    this.snapshot, {
    this.nearbyCheck = false,
    this.notice,
  });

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
  Role role = Role.technician;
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

  static const _roleKey = 'role';
  static const _siteKey = 'site';
  static const _alarmAskedKey = 'alarm_permission_asked';
  static const _managerTimingCheckKey = 'manager_timing_check_enabled';

  bool managerTimingCheckEnabled = true;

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
    state.profile = await state.profiles.load();
    state.assigned = await state.jobsRepository.load();
    state.role = prefs.getString(_roleKey) == 'manager' ? Role.manager : Role.technician;
    state.managerTimingCheckEnabled = prefs.getBool(_managerTimingCheckKey) ?? true;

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

  Future<void> setRole(Role r) async {
    role = r;
    notifyListeners();
    (await SharedPreferences.getInstance()).setString(_roleKey, r.name);
  }

  Future<void> setManagerTimingCheckEnabled(bool enabled) async {
    managerTimingCheckEnabled = enabled;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(_managerTimingCheckKey, enabled);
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
    final snapshot = await loadForecast(
      site: site,
      from: plannedStart,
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
    final workStart = siteTimeToUtc(days.first, manager.workStartMinutes);
    final workEnd = siteTimeToUtc(days.last, manager.workEndMinutes);

    var nearby = managerTimingCheckEnabled;
    String? notice;
    ForecastSnapshot snapshot;
    Future<ForecastSnapshot> load(Duration buffer) => loadForecast(
          site: site,
          from: workStart.subtract(buffer),
          to: workEnd.add(buffer),
          variables: rules.variables,
          cache: cache,
        );
    if (nearby) {
      try {
        snapshot = await load(managerWeatherBuffer);
      } on Object catch (e) {
        // Neither the API nor a saved copy covers the 4 h buffers.
        snapshot = await load(Duration.zero);
        nearby = false;
        notice = 'Nearby weather check switched off: no forecast covers '
            '${formatDayTime(workStart.subtract(managerWeatherBuffer))} to '
            '${formatDayTime(workEnd.add(managerWeatherBuffer))} ($e). '
            'Days were checked without the ${managerWeatherBuffer.inHours}-hour buffer.';
      }
    } else {
      snapshot = await load(Duration.zero);
    }
    lastSnapshot = snapshot;

    // The download time on the demo clock: the demo forecast is historical.
    final downloaded = snapshot.fetchedAt.isBefore(clock.now) ? snapshot.fetchedAt : clock.now;
    final cutoff = managerCutoff(downloaded);

    if (nearby) {
      final byTime = {for (final r in snapshot.rows) r.time: r};
      for (final d in days) {
        final start = siteTimeToUtc(d, manager.workStartMinutes);
        final end = siteTimeToUtc(d, manager.workEndMinutes);
        if (!end.isAfter(start) || end.isBefore(cutoff)) continue;
        final from = (start.isAfter(cutoff) ? start : cutoff).subtract(managerWeatherBuffer);
        final missing = firstMissingStep(byTime, from, end.add(managerWeatherBuffer).add(forecastStep));
        if (missing != null) {
          nearby = false;
          notice = 'Nearby weather check switched off: the forecast '
              '(${snapshot.sourceLabel.toLowerCase()}) has no data at ${formatDayTime(missing)}, '
              'which the ${managerWeatherBuffer.inHours}-hour buffer needs. '
              'Days were checked without it.';
          break;
        }
      }
    }
    if (notice != null) {
      debugPrint('[nearby weather check] $notice');
      await setManagerTimingCheckEnabled(false);
    }

    final results = [
      for (final d in days) DayResult(d, _assessManagerDay(snapshot, site, task, d, nearby ? cutoff : null)),
    ];
    notifyListeners();
    return WeekResult(site, task, results, snapshot, nearbyCheck: nearby, notice: notice);
  }

  /// One day within working hours. Go when a full window starts at the start
  /// of working hours, Delay when it starts later that day, else No-Go. A
  /// whole-period task needs the whole working period: Go or No-Go only.
  ///
  /// With a [cutoff], the nearby weather check also applies: a slot whose
  /// start or end is at or after [cutoff] needs every limit to hold within
  /// 4 h before or after it (see [assessManagerDay]).
  Assessment? _assessManagerDay(
    ForecastSnapshot snapshot,
    Site site,
    TaskRule task,
    DateTime day,
    DateTime? cutoff,
  ) {
    final start = siteTimeToUtc(day, manager.workStartMinutes);
    final end = siteTimeToUtc(day, manager.workEndMinutes);
    final hasData = snapshot.rows.any((r) => !r.time.isBefore(start) && r.time.isBefore(end));
    if (!hasData || !end.isAfter(start)) return null;
    final required = task.window ?? end.difference(start);
    if (cutoff != null) {
      return assessManagerDay(
        rows: snapshot.rows,
        task: task,
        site: site,
        workStart: start,
        workEnd: end,
        required: required,
        cutoff: cutoff,
      );
    }
    return checkTask(
      rows: snapshot.rows,
      task: task,
      site: site,
      plannedStart: start,
      required: required,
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
    final assignedSlot = a.workSlot!;
    assigned.add(AssignedJob(
      id: 'a${clock.now.millisecondsSinceEpoch}',
      crew: crew,
      siteId: a.site.id,
      siteLabel: a.site.label,
      taskId: a.task.id,
      taskLabel: a.task.label,
      start: assignedSlot.start,
      end: assignedSlot.end,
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
        taskLabel: task.label,
        start: start,
        end: start.add(task.window ?? length),
        from: 'Anna, site manager',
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
