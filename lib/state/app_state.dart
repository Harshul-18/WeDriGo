import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

import '../ai/interfaces.dart' show FormGuess;
import '../core/engine.dart';
import '../core/format.dart';
import '../core/region.dart';
import '../core/rules.dart';
import '../core/weather.dart';
import '../data/alarms.dart';
import '../data/control_room.dart';
import '../data/decision_log.dart';
import '../data/demo_clock.dart';
import '../data/people.dart';
import '../data/repositories.dart';
import '../data/server_config.dart';

/// How the Plan form is filled in: picking each field, or one sentence.
/// Both edit the same [PlanForm].
enum PlanInputMode {
  select('Select'),
  describe('Describe');

  final String label;
  const PlanInputMode(this.label);
}

/// The Plan form, one object for both roles and both input modes.
///
/// The technician checks [taskId] from [day] at [startMinutes]. The manager
/// checks [taskId] on [managerDays] days from [day], within [workStartUtcHour]
/// to [workEndUtcHour] UTC; [startMinutes] is not used there.
class PlanForm {
  String siteId;
  DateTime day;
  int startMinutes;

  /// Null until the user picks a task.
  String? taskId;

  PlanForm({required this.siteId, required this.day, required this.startMinutes, this.taskId});

  /// Changes whenever a field changes; tells the describe text when it is stale.
  String get key => '$siteId|$day|$startMinutes|$taskId';
}

/// Manager horizon and working hours from the challenge details (§1.1, §3.1,
/// §3.3): up to 5 days ahead, work from 08:00 to 17:00 UTC, Monday to Sunday.
const int managerDays = 5;
const int workStartUtcHour = 8;
const int workEndUtcHour = 17;

/// A finished check, ready for the result screen.
class CheckResult {
  final Assessment assessment;
  final ForecastSnapshot snapshot;

  /// Set when the check was for a job from the manager.
  final String? assignedJobId;

  /// Yellow warning: the first step near the planned work where a limit is
  /// exceeded (see [yellowWarningStep]). Null when there is none.
  final StepCheck? warning;

  /// The same yellow warning for the weather around the site: gusts,
  /// precipitation and lightning upstream, ice within 25 km (see
  /// [checkRegion]). Null when the check did not run.
  final RegionCheck? region;

  /// With a yellow warning: the earliest safe slot in the following 7 days.
  final TimeSlot? suggestedSlot;

  /// With a yellow warning: why the 7-day search could not run.
  final String? suggestionError;

  const CheckResult(
    this.assessment,
    this.snapshot, {
    this.assignedJobId,
    this.warning,
    this.region,
    this.suggestedSlot,
    this.suggestionError,
  });

  /// Limits exceeded near the site, earliest first.
  List<RegionWarning> get regionWarnings => region?.warnings ?? const [];

  /// True when the site or the area around it gives a yellow warning.
  bool get hasYellowWarning => warning != null || regionWarnings.isNotEmpty;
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
  final String? regionalNote;

  const WeekResult(this.site, this.task, this.days, this.snapshot, {this.regionalNote});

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

  /// The Plan form, shared by the select and describe views.
  late PlanForm form;

  /// Which Plan view is shown. Both edit [form].
  PlanInputMode inputMode = PlanInputMode.select;

  /// What was typed in the Describe view, kept while switching views.
  String describeText = '';

  /// The forecast copy behind the last check, for the "Forecast updated" line.
  ForecastSnapshot? lastSnapshot;

  /// The task just finished, shown on the "Task finished" screen.
  CheckIn? finished;

  /// The SMS the technician has already opened.
  DateTime? smsOpenedFor;

  Timer? _ticker;

  static const _siteKey = 'site';
  static const _taskKey = 'plan_task';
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
    // The last task picked comes back after a restart, if this role has it.
    final savedTask = prefs.getString(_taskKey);
    state.form = PlanForm(
      siteId: firstSite.id,
      day: today.add(const Duration(days: 1)),
      startMinutes: 8 * 60,
      taskId: state.planTasks.any((t) => t.id == savedTask) ? savedTask : null,
    );

    room.addListener(state.notifyListeners);
    clock.addListener(state.notifyListeners);
    log.addListener(state.notifyListeners);
    state._ticker = Timer.periodic(const Duration(seconds: 5), (_) => room.tick());
    return state;
  }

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
    if (!planTasks.any((t) => t.id == form.taskId)) update(() => form.taskId = null);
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

  /// The tasks in this role's task list: all six for the manager (site tasks
  /// first), the technician's own for the technician.
  List<TaskRule> get planTasks => role == Role.manager
      ? [...siteTasks, for (final t in rules.tasks.values) if (t.role != Role.manager) t]
      : technicianTasks;

  /// The picked task, or null when none is picked or this role lacks it.
  TaskRule? get planTask {
    final id = form.taskId;
    if (id == null || !planTasks.any((t) => t.id == id)) return null;
    return rules.tasks[id];
  }

  /// Picks the task and remembers it for the next start.
  void chooseTask(String id) {
    update(() => form.taskId = id);
    SharedPreferences.getInstance().then((prefs) => prefs.setString(_taskKey, id)).ignore();
  }

  void setInputMode(PlanInputMode mode) => update(() => inputMode = mode);

  /// Fills [form] from the Describe view. Fields the sentence does not name
  /// keep their value.
  void applyDescription(FormGuess guess) {
    if (guess.siteId != null && guess.siteId != form.siteId) changeSite(guess.siteId!);
    final site = siteById(form.siteId);
    if (guess.taskId != null && guess.taskId != form.taskId && planTasks.any((t) => t.id == guess.taskId)) {
      form.taskId = guess.taskId;
      SharedPreferences.getInstance().then((prefs) => prefs.setString(_taskKey, guess.taskId!)).ignore();
    }
    if (guess.day != null) form.day = site.clampDay(guess.day!);
    if (guess.startMinutes != null && role != Role.manager) form.startMinutes = guess.startMinutes!;
    notifyListeners();
  }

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
    if (id == form.siteId) return;
    final site = siteById(id);
    form.siteId = id;
    SharedPreferences.getInstance().then((prefs) => prefs.setString(_siteKey, id));
    if (myActive == null) clock.resetFor(site);
    form.day = site.clampDay(clock.today.add(const Duration(days: 1)));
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
  ///
  /// With [regional], the yellow warning also looks at the weather around
  /// the site ([checkRegion]). It downloads more and takes a few seconds, so
  /// only checks that open the result screen ask for it.
  Future<CheckResult> runCheck({
    required Site site,
    required TaskRule task,
    required DateTime day,
    required int startMinutes,
    Duration? required,
    String? assignedJobId,
    bool regional = false,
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
    final region = regional ? await _regionCheck(site, task, a.plannedStart, need, now) : null;
    TimeSlot? suggested;
    String? suggestionError;
    if (warning != null || (region?.warnings.isNotEmpty ?? false)) {
      // Search the following 7 local days for a safe start.
      final days = [for (var i = 1; i <= 7; i++) day.add(Duration(days: i))];
      final periods = _technicianOperationPeriods(site, days);
      final from = periods.first.start;
      final to = periods.last.end;
      try {
        final later = await loadForecast(
          site: site,
          from: from,
          to: to,
          variables: rules.variables,
          cache: cache,
        );
        final field = await _loadAreaField(site, task, from, to);
        suggested = _findAreaSafeSlot(rows: later.rows, task: task, periods: periods, required: need, field: field);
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
      region: region,
      suggestedSlot: suggested,
      suggestionError: suggestionError,
    );
  }

  /// Regional checks already done, so checking the same task again does not
  /// download the area again. The forecast is fixed (CLAUDE.md §5).
  final Map<String, RegionCheck> _regionCache = {};
  final Map<String, Future<RegionField>> _regionFieldCache = {};

  bool _hasNearbyLimits(TaskRule task) => task.organiserRule.limits.any(
        (l) => isUpstreamVariable(l.sourceVariable) || isIcingVariable(l.sourceVariable),
      );

  /// Loads regional forecast data for candidate slots, without the warning
  /// margins or lead-time cutoff used by [_regionCheck].
  Future<RegionField?> _loadAreaField(Site site, TaskRule task, DateTime from, DateTime to) async {
    if (!_hasNearbyLimits(task)) return null;
    if (cache.syntheticFor(site.id) != null) {
      throw StateError('Nearby weather is not included in the synthetic forecast.');
    }
    if (!useWeatherApi) {
      throw StateError('Nearby weather checks require the weather API to be enabled.');
    }
    if (phoneDataOff) throw const NoDataSignal();

    final key = '${site.id}|${task.id}|${from.millisecondsSinceEpoch}|${to.millisecondsSinceEpoch}';
    var pending = _regionFieldCache[key];
    if (pending == null) {
      pending = loadRegionField(
        site: site,
        limits: task.organiserRule.limits,
        from: from,
        to: to,
      );
      _regionFieldCache[key] = pending;
    }
    try {
      final field = await pending;
      if (field.problems.isNotEmpty) throw StateError(field.problems.join(' '));
      return field;
    } on Object {
      if (identical(_regionFieldCache[key], pending)) _regionFieldCache.remove(key);
      rethrow;
    }
  }

  List<TimeSlot> _technicianOperationPeriods(Site site, List<DateTime> days) => [
        for (final day in days)
          TimeSlot(siteTimeToUtc(day, _searchFrom), siteTimeToUtc(day, _searchUntil)),
      ];

  TimeSlot? _findAreaSafeSlot({
    required List<WeatherRow> rows,
    required TaskRule task,
    required List<TimeSlot> periods,
    required Duration required,
    RegionField? field,
  }) {
    final okTimes = suitableStepTimes(rows, task.organiserRule);
    for (final period in periods) {
      final slot = field == null
          ? earliestSlot(
              okTimes: okTimes,
              from: period.start,
              to: period.end,
              required: required,
            )
          : earliestSlotClearAround(
              okTimes: okTimes,
              field: field,
              from: period.start,
              to: period.end,
              required: required,
            );
      if (slot != null) return slot;
    }
    return null;
  }

  /// The weather around [site] over the yellow warning's hours: from
  /// [yellowWarningMargin] before [plannedStart] to the same after the
  /// end, counting only steps [yellowWarningLeadTime] after [now].
  Future<RegionCheck> _regionCheck(
    Site site,
    TaskRule task,
    DateTime plannedStart,
    Duration need,
    DateTime now,
  ) async {
    if (cache.syntheticFor(site.id) != null) {
      return RegionCheck.unavailable('The fake test site has no weather around it.');
    }
    if (!useWeatherApi) {
      return RegionCheck.unavailable('The weather API is switched off.');
    }
    final from = plannedStart.subtract(yellowWarningMargin);
    final to = plannedStart.add(need).add(yellowWarningMargin);
    final earliest = now.toUtc().add(yellowWarningLeadTime);
    final key = '${site.id}|${task.id}|${from.millisecondsSinceEpoch}|${to.millisecondsSinceEpoch}|'
        '${earliest.millisecondsSinceEpoch}';
    final cached = _regionCache[key];
    if (cached != null) return cached;
    final result = await checkRegion(
      site: site,
      limits: task.organiserRule.limits,
      from: from,
      to: to,
      earliest: earliest,
      taskFrom: plannedStart,
      taskTo: plannedStart.add(need),
    );
    for (final r in result.requests) {
      debugPrint('[nearby weather] $r');
    }
    // Keep only complete results; a failed download is tried again next time.
    if (result.problems.isEmpty) {
      if (_regionCache.length >= 16) _regionCache.remove(_regionCache.keys.first);
      _regionCache[key] = result;
    }
    return result;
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
    form
      ..day = siteDay(slot.start)
      ..startMinutes = siteMinutes(slot.start);
    notifyListeners();
    return checkTechnicianForm(regional: true);
  }

  /// Working hours the next-safe-day search looks in (local time). The
  /// 7-day rescheduleSlot search does not avoid nights; this one does.
  static const _searchFrom = 7 * 60;
  static const _searchUntil = 19 * 60;

  /// The first slot after the form's day, within working hours, where the task
  /// fits under the same limits that decide the verdict. Only days the start
  /// picker offers. Null when none.
  Future<TimeSlot?> findNextSafeSlot() async {
    final site = siteById(form.siteId);
    final task = planTask!;
    final need = task.window ?? const Duration(hours: 8);
    final days = [for (final d in pickerDays(site)) if (d.isAfter(form.day)) d];
    if (days.isEmpty) return null;
    final periods = _technicianOperationPeriods(site, days);
    final from = periods.first.start;
    final to = periods.last.end;
    final snapshot = await loadForecast(
      site: site,
      from: from,
      to: to,
      variables: rules.variables,
      cache: cache,
    );
    final field = await _loadAreaField(site, task, from, to);
    return _findAreaSafeSlot(rows: snapshot.rows, task: task, periods: periods, required: need, field: field);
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

  /// Checks the Plan form for the technician. Needs a task. [regional] as
  /// in [runCheck]: off for the Plan tab's automatic check.
  Future<CheckResult> checkTechnicianForm({bool regional = false}) => runCheck(
        site: siteById(form.siteId),
        task: planTask!,
        day: form.day,
        startMinutes: form.startMinutes,
        regional: regional,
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

  /// The manager's check: the picked task on each of the [managerDays] days
  /// from the form's day. Needs a task.
  Future<WeekResult> findBestDays() async {
    final week = await checkDays(siteById(form.siteId), planTask!, form.day, managerDays);
    lastSnapshot = week.snapshot;
    notifyListeners();
    return week;
  }

  /// [task] at [site] on each of [count] days from [from], within working
  /// hours. Days without forecast data have no assessment.
  Future<WeekResult> checkDays(Site site, TaskRule task, DateTime from, int count) async {
    final days = [for (var i = 0; i < count; i++) from.add(Duration(days: i))];
    final firstWork = workStart(days.first);
    final lastWork = workEnd(days.last);
    final snapshot = await loadForecast(
      site: site,
      from: firstWork,
      to: lastWork,
      variables: rules.variables,
      cache: cache,
    );
    final synthetic = cache.syntheticFor(site.id) != null;
    final hasNearbyLimits = _hasNearbyLimits(task);
    final String? regionalNote;
    final RegionField? field;
    if (!hasNearbyLimits) {
      regionalNote = null;
      field = null;
    } else if (synthetic) {
      regionalNote = 'Nearby weather is not included in the synthetic forecast.';
      field = null;
    } else if (!useWeatherApi || phoneDataOff) {
      regionalNote = 'Nearby weather could not be checked; enable connectivity to verify the surrounding area.';
      field = null;
    } else {
      regionalNote = null;
      field = await _loadAreaField(site, task, firstWork, lastWork);
    }
    return WeekResult(
      site,
      task,
      [
        for (final d in days)
          DayResult(
            d,
            assessDay(
              snapshot,
              site,
              task,
              d,
              nearbyWeatherAllows: field == null ? null : (slot) => !field!.breachIn(slot),
            ),
          ),
      ],
      snapshot,
      regionalNote: regionalNote,
    );
  }

  /// Working hours on [day], 08:00 to 17:00 UTC (challenge details §3.3).
  static DateTime workStart(DateTime day) => DateTime.utc(day.year, day.month, day.day, workStartUtcHour);
  static DateTime workEnd(DateTime day) => DateTime.utc(day.year, day.month, day.day, workEndUtcHour);

  /// One day within working hours. Go when a full window starts at the start
  /// of working hours, Delay when it starts later that day, else No-Go. A
  /// whole-period task needs the whole working period: Go or No-Go only.
  Assessment? assessDay(
    ForecastSnapshot snapshot,
    Site site,
    TaskRule task,
    DateTime day, {
    bool Function(TimeSlot slot)? nearbyWeatherAllows,
  }) {
    final start = workStart(day);
    final end = workEnd(day);
    final hasData = snapshot.rows.any((r) => !r.time.isBefore(start) && r.time.isBefore(end));
    if (!hasData) return null;
    return checkTask(
      rows: snapshot.rows,
      task: task,
      site: site,
      plannedStart: start,
      required: task.window ?? end.difference(start),
      periodEnd: end,
      slotAllowed: nearbyWeatherAllows,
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
  Future<AssignedJob> assign(Assessment a, String person, {bool simulated = false}) async {
    final slot = a.workSlot!;
    final job = AssignedJob(
      id: 'a${clock.now.millisecondsSinceEpoch}-${assigned.length}',
      assignee: person,
      siteId: a.site.id,
      siteLabel: a.site.label,
      taskId: a.task.id,
      taskLabel: a.task.label,
      start: slot.start,
      end: slot.end,
      from: '${profile?.name ?? 'Your'}, site manager',
      assignedAt: clock.now,
      simulated: simulated,
    );
    assigned.add(job);
    await jobsRepository.save(assigned);
    notifyListeners();
    return job;
  }

  /// Takes a job back: it disappears from the technician's My jobs and from
  /// the schedule.
  Future<void> unassign(String jobId) async {
    assigned.removeWhere((j) => j.id == jobId);
    await jobsRepository.save(assigned);
    notifyListeners();
  }

  /// Puts a job back after an undo, unchanged.
  Future<void> restoreJob(AssignedJob job) async {
    if (assigned.any((j) => j.id == job.id)) return;
    assigned.add(job);
    await jobsRepository.save(assigned);
    notifyListeners();
  }

  /// Open jobs for [task] at [site] on the local [day].
  List<AssignedJob> jobsFor(String siteId, String taskId, DateTime day) => [
        for (final j in assigned)
          if (j.siteId == siteId && j.taskId == taskId && siteDay(j.start) == day && j.status != AssignedStatus.done) j,
      ];

  /// Every job of [person] that starts on the local [day], by start time.
  List<AssignedJob> jobsOf(String person, DateTime day) =>
      [for (final j in assigned) if (j.assignee == person && siteDay(j.start) == day) j]
        ..sort((a, b) => a.start.compareTo(b.start));

  /// The people a manager can assign to: the demo technicians, and this
  /// phone's user for testing the technician side.
  List<String> get assignablePeople => [for (final t in demoTechnicians) t.name, ?profile?.name];

  /// Example week for the Schedule tab: each demo technician gets jobs on
  /// days where the weather fits the task, so the plan can be explained.
  /// Labelled as simulated.
  Future<int> seedDemoWeek() async {
    final site = siteById(form.siteId);
    final from = clock.today;
    assigned.removeWhere((j) => j.simulated && j.assignee != profile?.name);
    const plan = [
      ('blade_delamination_repair', 0),
      ('tower_inspection', 1),
      ('crane_operation', 2),
      ('blade_replacement', 0),
      ('major_corrective_maintenance', 1),
      ('tower_inspection', 2),
      ('blade_delamination_repair', 1),
    ];
    var added = 0;
    for (final (taskId, who) in plan) {
      final task = rules.tasks[taskId];
      if (task == null) continue;
      final person = demoTechnicians[who].name;
      final week = await checkDays(site, task, from, 7);
      for (final d in week.days) {
        final a = d.assessment;
        if (a == null || a.decision == Decision.noGo) continue;
        if (jobsOf(person, d.day).isNotEmpty) continue;
        await assign(a, person, simulated: true);
        added++;
        break;
      }
    }
    return added;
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
    form
      ..siteId = job.siteId
      ..day = day
      ..startMinutes = siteMinutes(job.start);
    if (planTasks.contains(task)) form.taskId = task.id;
    notifyListeners();
    return runCheck(
      site: siteById(job.siteId),
      task: task,
      day: day,
      startMinutes: siteMinutes(job.start),
      required: job.needs,
      assignedJobId: job.id,
      regional: true,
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
    clock.resetFor(siteById(form.siteId));
    form.day = clock.today.add(const Duration(days: 1));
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
    final site = siteById(form.siteId);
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
