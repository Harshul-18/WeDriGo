import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

import '../ai/assistant.dart' show AiLanguage;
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
import '../l10n/tr.dart';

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

  PlanForm({
    required this.siteId,
    required this.day,
    required this.startMinutes,
    this.taskId,
  });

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

  /// The technician's main Plan check must match a paired manager assignment.
  final bool requiresPairedAssignment;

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
    this.requiresPairedAssignment = false,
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

  /// A limit that breaks within 4 h after the work slot ends (see
  /// [weatherTurnAfter]). Information only.
  final StepCheck? turn;

  const DayResult(this.day, this.assessment, {this.turn});
}

class WeekResult {
  final Site site;
  final TaskRule task;
  final List<DayResult> days;
  final ForecastSnapshot snapshot;
  final String? regionalNote;

  const WeekResult(
    this.site,
    this.task,
    this.days,
    this.snapshot, {
    this.regionalNote,
  });

  /// The earliest clean Go (no value close to a limit, no weather turning
  /// right after), else the earliest Go, else the earliest Delay.
  DayResult? get bestDay {
    bool clean(DayResult d) => !d.assessment!.caution && d.turn == null;
    final checked = [
      for (final d in days)
        if (d.assessment != null) d,
    ];
    for (final d in checked) {
      if (d.assessment!.decision == Decision.go && clean(d)) return d;
    }
    for (final d in checked) {
      if (d.assessment!.decision == Decision.go) return d;
    }
    for (final d in checked) {
      if (d.assessment!.decision == Decision.delay) return d;
    }
    return null;
  }

  /// Why [bestDay] is the best, in a few words.
  String? get bestWhy {
    final b = bestDay;
    if (b == null) return null;
    final a = b.assessment!;
    if (a.decision == Decision.delay)
      return tr('No Go day; earliest day with a later start');
    if (!a.caution && b.turn == null) return tr('Earliest day with no warnings');
    return tr('Earliest Go day; every day has a warning');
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
  static const _languageKey = 'language';
  static const _developerModeKey = 'developer_mode';

  /// Developer mode: a bar at the top of every tab switches between the
  /// site manager's and the technician's screens.
  bool developerMode = false;

  Future<void> setDeveloperMode(bool on) async {
    developerMode = on;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_developerModeKey, on);
  }

  /// The app's language (all screens, texts and simulated SMS).
  AiLanguage language = AiLanguage.english;

  Future<void> setLanguage(AiLanguage l) async {
    language = l;
    currentLanguage = l;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_languageKey, l.name);
  }

  /// Loads the settings (server, saved copy or built-in files), the saved
  /// forecasts, jobs and profile.
  static Future<AppState> load() async {
    final config = await loadAppConfig();
    weatherEndpoint = config.weatherEndpoint;
    final rules = config.toRuleSet();

    final cache = ForecastCache();
    for (final file in [
      'assets/demo_forecast.json',
      'assets/fake_forecast.json',
    ]) {
      try {
        // Decoded here: loadString sends large files to an isolate.
        final bytes = await rootBundle.load(file);
        cache.bundled.add(
          parseBundledForecast(
            utf8.decode(
              bytes.buffer.asUint8List(
                bytes.offsetInBytes,
                bytes.lengthInBytes,
              ),
            ),
            rules.variables,
          ),
        );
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
        : {
            for (final e in rules.sites.entries)
              if (cache.syntheticFor(e.key) != null) e.key: e.value,
          };
    final firstSite =
        usable[prefs.getString(_siteKey)] ??
        (usable.isEmpty ? rules.sites.values.first : usable.values.first);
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
    final other = prefs.getString(_otherProfileKey);
    if (other != null)
      state.otherProfile = Profile.tryFromJson(
        jsonDecode(other) as Map<String, dynamic>,
      );
    state.assigned = await state.jobsRepository.load();
    state.weekRequests = await WeekRequest.load();

    final today = clock.today;
    // The last task picked comes back after a restart, if this role has it.
    final savedTask = prefs.getString(_taskKey);
    final savedLanguage = prefs.getString(_languageKey);
    state.developerMode = prefs.getBool(_developerModeKey) ?? false;
    state.detailedNearbyWeather = prefs.getBool(_detailedNearbyKey) ?? false;
    state.language = AiLanguage.values.firstWhere(
      (l) => l.name == savedLanguage,
      orElse: () => AiLanguage.english,
    );
    currentLanguage = state.language;
    state.form = PlanForm(
      siteId: firstSite.id,
      day: today.add(const Duration(days: 1)),
      startMinutes: 8 * 60,
      taskId: state.planTasks.any((t) => t.id == savedTask) ? savedTask : null,
    );

    room.addListener(state.notifyListeners);
    clock.addListener(state.notifyListeners);
    log.addListener(state.notifyListeners);
    state._ticker = Timer.periodic(
      const Duration(seconds: 5),
      (_) => room.tick(),
    );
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

  /// Technician: the number "Call supervisor" dials. Set in Settings; the
  /// supervisor is the site manager picked in setup.
  Future<void> setSupervisorPhone(String number) async {
    final p = profile;
    if (p == null) return;
    await saveProfile(p.copyWith(managerPhone: number.trim()));
  }

  Future<void> restoreJobs(List<AssignedJob> jobs) async {
    for (final job in jobs) {
      if (!assigned.any((j) => j.id == job.id)) assigned.add(job);
    }
    await jobsRepository.save(assigned);
    notifyListeners();
  }

  /// The smallest team a manager may assign: technicians never work alone.
  /// Larger teams are allowed.
  static const minTeamSize = 2;

  /// Which team [j] belongs to. Jobs saved with a team id use it; a job
  /// others joined (its id is their team id) uses its own id. Older jobs
  /// without a team id that share site, task and time are one team: they
  /// were assigned one by one before teams existed.
  String teamKeyOf(AssignedJob j) {
    if (j.teamId case final id?) return id;
    if (assigned.any((o) => o.teamId == j.id)) return j.id;
    return 'slot:${j.siteId}|${j.taskId}|'
        '${j.start.toIso8601String()}|${j.end.toIso8601String()}';
  }

  List<AssignedJob> teamFor(AssignedJob job) {
    final key = teamKeyOf(job);
    return [
      for (final j in assigned)
        if (teamKeyOf(j) == key) j,
    ];
  }

  /// The team members still working on [job] (not done).
  List<AssignedJob> activeTeamFor(AssignedJob job) => [
    for (final j in teamFor(job))
      if (j.status != AssignedStatus.done) j,
  ];

  int teamSizeFor(String jobId) {
    final job = _assignedById(jobId);
    return job == null ? 0 : teamFor(job).map((j) => j.assignee).toSet().length;
  }

  bool hasTwoTechnicians(String jobId) {
    final job = _assignedById(jobId);
    return job != null &&
        teamFor(job)
                .where((j) => j.status != AssignedStatus.done)
                .map((j) => j.assignee)
                .toSet()
                .length >=
            minTeamSize;
  }

  bool canUnassign(String jobId) {
    final size = teamSizeFor(jobId);
    return size < 2 || size > 2;
  }

  bool canUnassignTeam(String jobId) => teamSizeFor(jobId) == 2;

  List<AssignedJob> get jobsNeedingSecondTechnician {
    final seen = <String>{};
    return [
      for (final j in assigned)
        if (j.status == AssignedStatus.planned &&
            !j.simulated &&
            !hasTwoTechnicians(j.id) &&
            seen.add(teamKeyOf(j)))
          j,
    ];
  }

  static const _otherProfileKey = 'profile_other_role';

  /// The profile of the other role on this phone (developer mode and the
  /// debug switch): the technician and the site manager are two people.
  Profile? otherProfile;

  /// The technician on this phone, whichever role is shown now.
  Profile get technicianProfile {
    final p = profile;
    if (p != null && p.role == Role.technician) return p;
    final o = otherProfile;
    if (o != null && o.role == Role.technician) return o;
    return p == null ? Profile.demo : _profileFor(p, Role.technician);
  }

  /// The name of the technician on this phone.
  String get phoneTechnician => technicianProfile.name;

  /// A profile for [role] made from [from]: the technician's own site
  /// manager, or a demo technician who reports to the manager.
  static Profile _profileFor(Profile from, Role role) {
    if (role == Role.manager) {
      final m = demoManagers.firstWhere(
        (m) => m.name == from.managerName,
        orElse: () => demoManagers.first,
      );
      return Profile(name: m.name, phone: m.phone, role: Role.manager);
    }
    final name = from.name == Profile.demo.name
        ? 'Sam Test'
        : Profile.demo.name;
    return Profile(
      name: name,
      phone: Profile.demo.phone,
      role: Role.technician,
      managerName: from.name,
      managerPhone: from.phone,
    );
  }

  /// Debug only (Settings, developer bar): shows the other role's screens
  /// with that role's own profile. The current profile is kept for the way back.
  Future<void> switchRole() async {
    final p = profile;
    if (p == null) return;
    final target = p.role == Role.manager ? Role.technician : Role.manager;
    final o = otherProfile;
    final next = o != null && o.role == target ? o : _profileFor(p, target);
    otherProfile = p;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_otherProfileKey, jsonEncode(p.toJson()));
    await saveProfile(next);
    if (!planTasks.any((t) => t.id == form.taskId))
      update(() => form.taskId = null);
  }

  /// Developer mode: shows [r]'s screens.
  Future<void> setRole(Role r) async {
    if (r != role) await switchRole();
  }

  /// The profile before the last "Restart setup", to fill the form again.
  Profile? previousProfile;

  /// Debug only (Settings): forgets the profile, so setup starts again.
  /// Jobs, check-ins and the decision log are kept.
  Future<void> restartSetup() async {
    previousProfile = profile;
    profile = null;
    otherProfile = null;
    await profiles.clear();
    await (await SharedPreferences.getInstance()).remove(_otherProfileKey);
    notifyListeners();
  }

  // ------------------------------------------------------------------ Tasks

  /// Tasks a technician sees. Every task if the file has none for them.
  List<TaskRule> get technicianTasks {
    final tasks = [
      for (final t in rules.tasks.values)
        if (t.role == Role.technician) t,
    ];
    return tasks.isEmpty ? rules.tasks.values.toList() : tasks;
  }

  List<TaskRule> get siteTasks => [
    for (final t in rules.tasks.values)
      if (t.role == Role.manager) t,
  ];

  /// The tasks in this role's task list: all six for the manager (site tasks
  /// first), the technician's own for the technician.
  List<TaskRule> get planTasks => role == Role.manager
      ? [
          ...siteTasks,
          for (final t in rules.tasks.values)
            if (t.role != Role.manager) t,
        ]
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
    SharedPreferences.getInstance()
        .then((prefs) => prefs.setString(_taskKey, id))
        .ignore();
  }

  void setInputMode(PlanInputMode mode) => update(() => inputMode = mode);

  /// Fills [form] from the Describe view. Fields the sentence does not name
  /// keep their value.
  void applyDescription(FormGuess guess) {
    // "Tomorrow" was read against today's clock; a site change can move the
    // demo clock, so keep the day relative to it.
    final offset = guess.day?.difference(clock.today);
    if (guess.siteId != null && guess.siteId != form.siteId)
      changeSite(guess.siteId!);
    final site = siteById(form.siteId);
    if (guess.taskId != null &&
        guess.taskId != form.taskId &&
        planTasks.any((t) => t.id == guess.taskId)) {
      form.taskId = guess.taskId;
      SharedPreferences.getInstance()
          .then((prefs) => prefs.setString(_taskKey, guess.taskId!))
          .ignore();
    }
    if (offset != null) form.day = site.clampDay(clock.today.add(offset));
    if (guess.startMinutes != null && role != Role.manager)
      form.startMinutes = guess.startMinutes!;
    notifyListeners();
  }

  /// Sites the pickers offer. While the weather API is off, only sites with
  /// synthetic data (the fake test site).
  List<Site> get availableSites {
    if (useWeatherApi) return rules.sites.values.toList();
    final fake = [
      for (final s in rules.sites.values)
        if (cache.syntheticFor(s.id) != null) s,
    ];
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
    SharedPreferences.getInstance().then(
      (prefs) => prefs.setString(_siteKey, id),
    );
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
    bool requiresPairedAssignment = false,
  }) async {
    final plannedStart = siteTimeToUtc(day, startMinutes);
    final need = task.window ?? required ?? const Duration(hours: 8);
    var periodEnd = plannedStart.add(const Duration(hours: 24));
    if (periodEnd.isBefore(plannedStart.add(need)))
      periodEnd = plannedStart.add(need);
    final now = clock.now;
    final snapshot = await _loadWithWarningMargins(
      site,
      plannedStart,
      periodEnd,
      need,
    );
    final a = checkTask(
      rows: snapshot.rows,
      task: task,
      site: site,
      plannedStart: plannedStart,
      required: need,
      periodEnd: periodEnd,
    );
    final warning = a.decision == Decision.noGo
        ? null
        : yellowWarningStep(
            rows: snapshot.rows,
            task: task,
            plannedStart: a.plannedStart,
            required: need,
            now: now,
          );
    final region = regional
        ? await _regionCheck(site, task, a.plannedStart, need, now)
        : null;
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
        // Fast mode: the site's own forecast; the 7-day area download
        // (~40 MB) only in detailed mode.
        final field = detailedNearbyWeather
            ? await _loadAreaField(site, task, from, to)
            : null;
        suggested = _findAreaSafeSlot(
          rows: later.rows,
          task: task,
          periods: periods,
          required: need,
          field: field,
        );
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
      requiresPairedAssignment: requiresPairedAssignment,
      warning: warning,
      region: region,
      suggestedSlot: suggested,
      suggestionError: suggestionError,
    );
  }

  /// Regional checks already done, so checking the same task again does not
  /// download the area again. The forecast is fixed (CLAUDE.md §5).
  final Map<String, RegionCheck> _regionCache = {};

  static const _detailedNearbyKey = 'detailed_nearby_weather';

  /// Off (default): nearby weather on a ~10 km grid around the work hours,
  /// and the "next suitable start" from the site's own forecast. On: the
  /// API's full 3 km grid, also for the 7-day suggestion (up to ~50 MB,
  /// ~20 s per check). Set in Settings.
  bool detailedNearbyWeather = false;

  Future<void> setDetailedNearbyWeather(bool on) async {
    detailedNearbyWeather = on;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_detailedNearbyKey, on);
  }

  DownloadBudget get _regionBudget =>
      detailedNearbyWeather ? DownloadBudget.standard : DownloadBudget.fast;
  final Map<String, Future<RegionField>> _regionFieldCache = {};

  bool _hasNearbyLimits(TaskRule task) => task.organiserRule.limits.any(
    (l) =>
        isUpstreamVariable(l.sourceVariable) ||
        isIcingVariable(l.sourceVariable),
  );

  /// Loads regional forecast data for candidate slots, without the warning
  /// margins or lead-time cutoff used by [_regionCheck].
  Future<RegionField?> _loadAreaField(
    Site site,
    TaskRule task,
    DateTime from,
    DateTime to,
  ) async {
    if (!_hasNearbyLimits(task)) return null;
    if (cache.syntheticFor(site.id) != null) {
      throw StateError(
        tr('Nearby weather is not included in the synthetic forecast.'),
      );
    }
    if (!useWeatherApi) {
      throw StateError(
        tr('Nearby weather checks require the weather API to be enabled.'),
      );
    }
    if (phoneDataOff) throw const NoDataSignal();

    final key =
        '${site.id}|${task.id}|${from.millisecondsSinceEpoch}|${to.millisecondsSinceEpoch}|$detailedNearbyWeather';
    var pending = _regionFieldCache[key];
    if (pending == null) {
      pending = loadRegionField(
        site: site,
        limits: task.organiserRule.limits,
        from: from,
        to: to,
        budget: _regionBudget,
      );
      _regionFieldCache[key] = pending;
    }
    try {
      final field = await pending;
      if (field.problems.isNotEmpty) throw StateError(field.problems.join(' '));
      return field;
    } on Object {
      if (identical(_regionFieldCache[key], pending))
        _regionFieldCache.remove(key);
      rethrow;
    }
  }

  List<TimeSlot> _technicianOperationPeriods(Site site, List<DateTime> days) =>
      [
        for (final day in days)
          TimeSlot(
            siteTimeToUtc(day, _searchFrom),
            siteTimeToUtc(day, _searchUntil),
          ),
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
      return RegionCheck.unavailable(
        tr('The fake test site has no weather around it.'),
      );
    }
    if (!useWeatherApi) {
      return RegionCheck.unavailable(tr('The weather API is switched off.'));
    }
    final from = plannedStart.subtract(yellowWarningMargin);
    final to = plannedStart.add(need).add(yellowWarningMargin);
    final earliest = now.toUtc().add(yellowWarningLeadTime);
    final key =
        '${site.id}|${task.id}|${from.millisecondsSinceEpoch}|${to.millisecondsSinceEpoch}|'
        '${earliest.millisecondsSinceEpoch}|$detailedNearbyWeather';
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
      budget: _regionBudget,
    );
    for (final r in result.requests) {
      debugPrint('[nearby weather] $r');
    }
    // Keep only complete results; a failed download is tried again next time.
    if (result.problems.isEmpty) {
      if (_regionCache.length >= 16)
        _regionCache.remove(_regionCache.keys.first);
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
      final cached = await cache.findCovering(
        site.id,
        plannedStart,
        periodEnd,
        rules.variables,
      );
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
    final days = [
      for (final d in pickerDays(site))
        if (d.isAfter(form.day)) d,
    ];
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
    final field = detailedNearbyWeather
        ? await _loadAreaField(site, task, from, to)
        : null;
    return _findAreaSafeSlot(
      rows: snapshot.rows,
      task: task,
      periods: periods,
      required: need,
      field: field,
    );
  }

  /// The site manager from setup (name, or a fallback label).
  String get managerName {
    final p = profile;
    return p == null || p.managerName.isEmpty
        ? tr('your site manager')
        : p.managerName;
  }

  /// Simulated SMS to the site manager that [a] cannot be done as planned.
  /// One SMS segment (160 characters at most).
  Future<String> tellManager(Assessment a) async {
    final who = profile?.name ?? tr('Technician');
    final when = '${formatDay(a.plannedStart)} ${formatClock(a.plannedStart)}';
    var text =
        trf('WeDriGo: {0} cannot do {1} at {2}, {3}. No safe {4} window in the next 24 h.', [who, a.task.label, a.site.label, when, formatDuration(a.required)]);
    if (text.length > 160) {
      text =
          trf('WeDriGo: {0} cannot do {1}, {2}. No safe window in 24 h.', [who, a.task.label, when]);
    }
    if (text.length > 160) text = text.substring(0, 160);
    await room.sendSms(managerName, text);
    return text;
  }

  /// Checks the Plan form for the technician. Needs a task. [regional] as
  /// in [runCheck]: off for the Plan tab's automatic check.
  Future<CheckResult> checkTechnicianForm({bool regional = false}) async {
    final start = siteTimeToUtc(form.day, form.startMinutes);
    final assignedJob = assigned.where((job) {
      return job.assignee == technicianProfile.name &&
          job.status != AssignedStatus.done &&
          job.siteId == form.siteId &&
          job.taskId == form.taskId &&
          job.start == start;
    }).firstOrNull;
    if (assignedJob != null && assignedJob.status == AssignedStatus.isNew) {
      assignedJob.status = AssignedStatus.planned;
      await jobsRepository.save(assigned);
      notifyListeners();
    }
    return runCheck(
      site: siteById(form.siteId),
      task: planTask!,
      day: form.day,
      startMinutes: form.startMinutes,
      required: assignedJob?.needs,
      assignedJobId: assignedJob?.id,
      requiresPairedAssignment: true,
      regional: regional,
    );
  }

  // ------------------------------------------------------------ Active task

  /// This phone's task in progress.
  CheckIn? get myActive =>
      profile == null ? null : room.activeFor(profile!.name);

  Future<void> startTask(CheckResult r) async {
    final jobId = r.assignedJobId;
    if ((r.requiresPairedAssignment && jobId == null) ||
        (jobId != null && !hasTwoTechnicians(jobId))) {
      throw StateError(
        tr('A second technician must be assigned before this task can start.'),
      );
    }
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_alarmAskedKey) != true) {
      await alarm.requestPermissions();
      await prefs.setBool(_alarmAskedKey, true);
    }
    final p = profile ?? Profile.demo;
    await room.checkIn(
      r.assessment,
      r.snapshot,
      technician: p.name,
      descent: r.assessment.task.getDown,
      assignedJobId: r.assignedJobId,
    );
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
    final body =
        trf('Be down by {0}. {1} at {2}.', [formatClock(c.phoneDownBy), c.taskLabel, c.siteLabel]);
    if (c.alertConfirmedAt != null) {
      await alarm.cancel();
      await alarm.scheduleReminder(
        at: c.phoneDownBy.subtract(const Duration(minutes: 5)),
        demoNow: clock.now,
        body: body,
      );
    } else if (c.alertRinging) {
      await alarm.scheduleAlarm(
        alarmAt: clock.now.add(const Duration(seconds: 2)),
        demoNow: clock.now,
        body: body,
      );
    } else {
      await alarm.scheduleAlarm(
        alarmAt: c.climbDownAt,
        demoNow: clock.now,
        body: body,
      );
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
    final week = await checkDays(
      siteById(form.siteId),
      planTask!,
      form.day,
      managerDays,
    );
    lastSnapshot = week.snapshot;
    notifyListeners();
    return week;
  }

  /// [task] at [site] on each of [count] days from [from], within working
  /// hours. Days without forecast data have no assessment.
  Future<WeekResult> checkDays(
    Site site,
    TaskRule task,
    DateTime from,
    int count,
  ) async {
    final days = [for (var i = 0; i < count; i++) from.add(Duration(days: i))];
    final firstWork = workStart(days.first);
    final lastWork = workEnd(days.last);
    ForecastSnapshot snapshot;
    try {
      snapshot = await loadForecast(
        site: site,
        from: firstWork,
        to: lastWork.add(yellowWarningMargin),
        variables: rules.variables,
        cache: cache,
      );
    } on NoForecastData {
      rethrow;
    } on Object {
      final cached = await cache.findCovering(
        site.id,
        firstWork,
        lastWork,
        rules.variables,
      );
      if (cached == null) rethrow;
      snapshot = cached;
    }
    final synthetic = cache.syntheticFor(site.id) != null;
    final String? regionalNote;
    final RegionField? field;
    if (!_hasNearbyLimits(task)) {
      regionalNote = null;
      field = null;
    } else if (synthetic) {
      regionalNote =
          tr('Nearby weather is not included in the synthetic forecast.');
      field = null;
    } else if (!useWeatherApi || phoneDataOff) {
      regionalNote = tr('Nearby weather could not be checked; enable connectivity to verify the surrounding area.');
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
          if (assessDay(
                snapshot,
                site,
                task,
                d,
                nearbyWeatherAllows: field == null
                    ? null
                    : (slot) => !field!.breachIn(slot),
              )
              case final a?)
            DayResult(
              d,
              a,
              turn: a.workSlot == null
                  ? null
                  : weatherTurnAfter(
                      rows: snapshot.rows,
                      task: task,
                      slot: a.workSlot!,
                    ),
            )
          else
            DayResult(d, null),
      ],
      snapshot,
      regionalNote: regionalNote,
    );
  }

  /// Working hours on [day], 08:00 to 17:00 UTC (challenge details §3.3).
  static DateTime workStart(DateTime day) =>
      DateTime.utc(day.year, day.month, day.day, workStartUtcHour);
  static DateTime workEnd(DateTime day) =>
      DateTime.utc(day.year, day.month, day.day, workEndUtcHour);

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
    final hasData = snapshot.rows.any(
      (r) => !r.time.isBefore(start) && r.time.isBefore(end),
    );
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
  /// [exceptJobId]: a job being moved, which does not block itself.
  String? busyReason(
    String person,
    TimeSlot slot, {
    String? exceptJobId,
    String? exceptTeamId,
  }) {
    for (final j in assigned) {
      if (j.id != exceptJobId &&
          teamKeyOf(j) != exceptTeamId &&
          j.assignee == person &&
          j.status != AssignedStatus.done &&
          TimeSlot(j.start, j.end).overlaps(slot)) {
        return trf('Busy until {0}', [formatClock(j.end)]);
      }
    }
    for (final c in room.active) {
      if (c.technician == person &&
          TimeSlot(c.workStart, c.mustBeDownBy).overlaps(slot)) {
        return trf('Busy until {0}', [formatClock(c.mustBeDownBy)]);
      }
    }
    return null;
  }

  /// Gives the day's work slot to a team. Manager-created teams must have at
  /// least two different technicians.
  Future<List<AssignedJob>> assignTeam(
    Assessment a,
    Iterable<String> people, {
    bool simulated = false,
  }) async {
    final names = people.toSet().toList();
    if (names.length < minTeamSize) {
      throw ArgumentError(tr('Choose at least two technicians.'));
    }
    final slot = a.workSlot!;
    for (final person in names) {
      if (busyReason(person, slot) case final busy?) {
        throw StateError(trf('{0} is not available: {1}.', [person, busy]));
      }
    }

    final now = clock.now.millisecondsSinceEpoch;
    final teamId = 'team$now-${assigned.length}';
    final jobs = <AssignedJob>[];
    for (final person in names) {
      final job = AssignedJob(
        id: 'a$now-${assigned.length}',
        teamId: teamId,
        assignee: person,
        siteId: a.site.id,
        siteLabel: a.site.label,
        taskId: a.task.id,
        taskLabel: a.task.labelEn,
        start: slot.start,
        end: slot.end,
        from: trf('{0}, site manager', [profile?.name ?? tr('Your')]),
        assignedAt: clock.now,
        simulated: simulated,
      );
      assigned.add(job);
      jobs.add(job);
      for (final r in openWeekRequests) {
        if (r.technician == person &&
            r.taskId == a.task.id &&
            r.siteId == a.site.id) {
          await closeWeekRequest(r);
        }
      }
    }
    await jobsRepository.save(assigned);
    notifyListeners();
    return jobs;
  }

  /// Adds [people] to an existing one-person job without changing its time.
  Future<List<AssignedJob>> addTechniciansToJob(
    String jobId,
    Iterable<String> people,
  ) async {
    final original = _assignedById(jobId);
    if (original == null) throw StateError(tr('This job is no longer available.'));
    final team = teamFor(original);
    final existing = {
      for (final j in team)
        if (j.status != AssignedStatus.done) j.assignee,
    };
    final names = people.toSet();
    if (names.isEmpty || names.any(existing.contains)) {
      throw ArgumentError(
        tr('Choose a technician who is not already on this job.'),
      );
    }
    final slot = TimeSlot(original.start, original.end);
    for (final person in names) {
      if (busyReason(person, slot) case final busy?) {
        throw StateError(trf('{0} is not available: {1}.', [person, busy]));
      }
    }

    final added = <AssignedJob>[];
    final teamId = teamKeyOf(original);
    final now = clock.now.millisecondsSinceEpoch;
    for (final person in names) {
      final job = AssignedJob(
        id: 'a$now-${assigned.length}',
        teamId: teamId,
        assignee: person,
        siteId: original.siteId,
        siteLabel: original.siteLabel,
        taskId: original.taskId,
        taskLabel: original.taskLabelEn,
        start: original.start,
        end: original.end,
        from: original.from,
        assignedAt: clock.now,
        simulated: original.simulated,
      );
      assigned.add(job);
      added.add(job);
      for (final r in openWeekRequests) {
        if (r.technician == person &&
            r.taskId == original.taskId &&
            r.siteId == original.siteId) {
          await closeWeekRequest(r);
        }
      }
    }
    await jobsRepository.save(assigned);
    notifyListeners();
    return added;
  }

  // ------------------------------------------------------- Week requests

  /// Requests from technicians after a No-Go ("check the week").
  List<WeekRequest> weekRequests = [];

  /// The request the manager is working on: its technician is picked first
  /// in the assign sheet.
  WeekRequest? openedRequest;

  /// Open requests, to any manager.
  List<WeekRequest> get openWeekRequests => [
    for (final r in weekRequests)
      if (r.open) r,
  ];

  /// Open requests for the manager shown now: those addressed to them, and
  /// those from a technician who has not chosen a site manager.
  List<WeekRequest> get myWeekRequests => [
    for (final r in openWeekRequests)
      if (r.managerName == profile?.name ||
          !demoManagers.any((m) => m.name == r.managerName))
        r,
  ];

  /// Technician, after a No-Go: asks the site manager to check the week for
  /// this task and send a job. Returns false if the same request is open.
  Future<bool> askManagerToCheckWeek(Assessment a) async {
    final me = profile?.name ?? '';
    final day = siteDay(a.plannedStart);
    if (openWeekRequests.any(
      (r) =>
          r.technician == me &&
          r.taskId == a.task.id &&
          r.siteId == a.site.id &&
          r.day == day,
    )) {
      return false;
    }
    weekRequests.add(
      WeekRequest(
        id: 'w${clock.now.millisecondsSinceEpoch}-${weekRequests.length}',
        technician: me,
        managerName: managerName,
        siteId: a.site.id,
        siteLabel: a.site.label,
        taskId: a.task.id,
        taskLabel: a.task.labelEn,
        day: day,
        sentAt: clock.now,
      ),
    );
    await WeekRequest.save(weekRequests);
    notifyListeners();
    return true;
  }

  /// Manager: fills the Plan form with the request's site, task and day, so
  /// the week is checked for it.
  void openWeekRequest(WeekRequest r) {
    openedRequest = r;
    changeSite(r.siteId);
    final site = siteById(r.siteId);
    update(() {
      form.taskId = r.taskId;
      form.day = site.clampDay(
        r.day.isBefore(clock.today) ? clock.today : r.day,
      );
      inputMode = PlanInputMode.select;
    });
  }

  Future<void> closeWeekRequest(WeekRequest r) async {
    r.closedAt = clock.now;
    if (openedRequest?.id == r.id) openedRequest = null;
    await WeekRequest.save(weekRequests);
    notifyListeners();
  }

  /// "Start later": the technician keeps the checked work slot as one of
  /// their own planned jobs (My jobs → Upcoming).
  Future<AssignedJob> saveForLater(Assessment a) async {
    final slot = a.workSlot!;
    final job = AssignedJob(
      id: 'own${clock.now.millisecondsSinceEpoch}-${assigned.length}',
      assignee: profile?.name ?? '',
      siteId: a.site.id,
      siteLabel: a.site.label,
      taskId: a.task.id,
      taskLabel: a.task.labelEn,
      start: slot.start,
      end: slot.end,
      from: tr('You'),
      assignedAt: clock.now,
      status: AssignedStatus.planned,
    );
    assigned.add(job);
    await jobsRepository.save(assigned);
    notifyListeners();
    return job;
  }

  /// Takes a job back: it disappears from the technician's My jobs and from
  /// the schedule.
  /// Moves [job] to [assignee] and [slot]. The moved job counts as new, so
  /// the technician sees the change. Returns the job as it was, for Undo.
  Future<List<AssignedJob>> moveJob(
    AssignedJob job, {
    required String assignee,
    required TimeSlot slot,
  }) async {
    final team = teamFor(job)
        .where((j) => j.status != AssignedStatus.done)
        .toList();
    if (team.any((j) => j.id != job.id && j.assignee == assignee)) {
      throw StateError(trf('{0} is already assigned to this team.', [assignee]));
    }
    for (final member in team) {
      final person = member.id == job.id ? assignee : member.assignee;
      if (busyReason(person, slot, exceptTeamId: teamKeyOf(job))
          case final busy?) {
        throw StateError(trf('{0} is not available: {1}.', [person, busy]));
      }
    }
    final before = [...team];
    // Fixed before anything moves: an older job's team comes from its slot.
    final teamId = teamKeyOf(job);
    for (final member in team) {
      final index = assigned.indexWhere((j) => j.id == member.id);
      if (index < 0) continue;
      assigned[index] = AssignedJob(
        id: member.id,
        teamId: teamId,
        assignee: member.id == job.id ? assignee : member.assignee,
        siteId: member.siteId,
        siteLabel: member.siteLabel,
        taskId: member.taskId,
        taskLabel: member.taskLabelEn,
        start: slot.start,
        end: slot.end,
        from: member.from,
        assignedAt: clock.now,
        simulated: member.simulated,
      );
    }
    await jobsRepository.save(assigned);
    notifyListeners();
    return before;
  }

  /// Puts a moved team back as it was (Undo after [moveJob]).
  Future<void> replaceTeam(List<AssignedJob> jobs) async {
    for (final job in jobs) {
      final i = assigned.indexWhere((j) => j.id == job.id);
      if (i < 0) continue;
      assigned[i] = job;
    }
    await jobsRepository.save(assigned);
    notifyListeners();
  }

  Future<bool> unassign(String jobId) async {
    if (!canUnassign(jobId)) return false;
    assigned.removeWhere((j) => j.id == jobId);
    await jobsRepository.save(assigned);
    notifyListeners();
    return true;
  }

  /// Why removing the jobs [leavingIds] is not allowed, or null. A team of
  /// two or more may not be left with one person: keep at least
  /// [minTeamSize], or remove them all. Someone already alone may stay.
  String? unassignProblem(Set<String> leavingIds) {
    final teams = <String, List<AssignedJob>>{};
    for (final j in assigned) {
      if (leavingIds.contains(j.id)) {
        teams.putIfAbsent(teamKeyOf(j), () => activeTeamFor(j));
      }
    }
    for (final team in teams.values) {
      final stay = [
        for (final j in team)
          if (!leavingIds.contains(j.id)) j.assignee,
      ];
      if (team.length >= minTeamSize &&
          stay.isNotEmpty &&
          stay.length < minTeamSize) {
        return trf('{0} would be left alone. Keep at least {1} together, or unassign them too.', [stay.join(tr(' and ')), minTeamSize]);
      }
    }
    return null;
  }

  /// Removes the jobs [leavingIds], which may belong to several teams.
  /// See [unassignProblem] for what is not allowed.
  Future<List<AssignedJob>> unassignJobs(Set<String> leavingIds) async {
    final removed = [
      for (final j in assigned)
        if (leavingIds.contains(j.id)) j,
    ];
    if (removed.isEmpty) throw ArgumentError(tr('Choose who to unassign.'));
    if (unassignProblem(leavingIds) case final problem?) {
      throw ArgumentError(problem);
    }
    assigned.removeWhere((j) => leavingIds.contains(j.id));
    await jobsRepository.save(assigned);
    notifyListeners();
    return removed;
  }

  /// Removes the members [memberIds] (job ids) of [jobId]'s team.
  Future<List<AssignedJob>> unassignMembers(
    String jobId,
    Set<String> memberIds,
  ) {
    final job = _assignedById(jobId);
    if (job == null) return Future.value(const []);
    final team = {for (final j in activeTeamFor(job)) j.id};
    return unassignJobs(memberIds.intersection(team));
  }

  /// Removes the entire team, for paired removal or assignment undo.
  Future<List<AssignedJob>> unassignTeam(String jobId) async {
    final job = _assignedById(jobId);
    if (job == null) return [];
    final removed = teamFor(job);
    final ids = {for (final j in removed) j.id};
    assigned.removeWhere((j) => ids.contains(j.id));
    await jobsRepository.save(assigned);
    notifyListeners();
    return removed;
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
      if (j.siteId == siteId &&
          j.taskId == taskId &&
          siteDay(j.start) == day &&
          j.status != AssignedStatus.done)
        j,
  ];

  /// Every job of [person] that starts on the local [day], by start time.
  List<AssignedJob> jobsOf(String person, DateTime day) => [
    for (final j in assigned)
      if (j.assignee == person && siteDay(j.start) == day) j,
  ]..sort((a, b) => a.start.compareTo(b.start));

  /// The people a manager can assign to: the demo technicians, and this
  /// phone's user for testing the technician side.
  List<String> get assignablePeople => [
    for (final t in demoTechnicians) t.name,
    phoneTechnician,
  ];

  /// Example week for the Schedule tab: each demo technician gets jobs on
  /// days where the weather fits the task, so the plan can be explained.
  /// Labelled as simulated.
  Future<int> seedDemoWeek() async {
    final site = siteById(form.siteId);
    final from = clock.today;
    assigned.removeWhere((j) => j.simulated);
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
        final slot = a.workSlot!;
        if (jobsOf(person, d.day).isNotEmpty ||
            busyReason(person, slot) != null)
          continue;
        final buddy = assignablePeople
            .where((name) => name != person && busyReason(name, slot) == null)
            .firstOrNull;
        if (buddy == null) continue;
        await assignTeam(a, [person, buddy], simulated: true);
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

  List<AssignedJob> get myJobs => [
    for (final j in assigned)
      if (j.assignee == profile?.name) j,
  ];

  int get newJobCount =>
      myJobs.where((j) => j.status == AssignedStatus.isNew).length;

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
      if (!c.active &&
          !c.simulated &&
          c.technician == profile?.name &&
          c.assignedJobId == null)
        c,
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
    notifyListeners();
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
      if (saved != null)
        rowsBySite[c.siteId] = addSyntheticStorm(saved.rows, stormFrom);
    }
    final result = await room.applyForecastRun(
      rowsFor: (c) => rowsBySite[c.siteId],
      taskFor: (c) => rules.tasks[c.taskId],
    );
    await syncAlarm();
    return trf('Synthetic storm from {0}. {1} of {2} active task(s) affected.', [formatClock(stormFrom), result.worse, result.checked]);
  }

  /// Example jobs for My jobs and the Technicians tab, labelled as simulated.
  Future<void> seedDemoJobs() async {
    final p = technicianProfile;
    final site = siteById(form.siteId);
    final today = clock.today;
    DateTime next(int weekday, {DateTime? after}) {
      var d = (after ?? today).add(const Duration(days: 1));
      while (d.weekday != weekday) {
        d = d.add(const Duration(days: 1));
      }
      return d;
    }

    AssignedJob job(
      String taskId,
      DateTime day,
      int startMin,
      Duration length,
      AssignedStatus status, {
      DateTime? doneAt,
      String? assignee,
      String? teamId,
    }) {
      final task = rules.tasks[taskId] ?? rules.tasks.values.first;
      final start = siteTimeToUtc(day, startMin);
      return AssignedJob(
        id: 'demo-$taskId-${day.millisecondsSinceEpoch}-${assignee ?? p.name}',
        teamId: teamId,
        assignee: assignee ?? p.name,
        siteId: site.id,
        siteLabel: site.label,
        taskId: task.id,
        taskLabel: task.labelEn,
        start: start,
        end: start.add(task.window ?? length),
        from:
            trf('{0}, site manager', [p.managerName.isEmpty ? demoManagers.first.name : p.managerName]),
        assignedAt: siteTimeToUtc(today, 7 * 60 + 40),
        status: status,
        doneAt: doneAt,
        simulated: true,
      );
    }

    final thursday = next(DateTime.thursday);
    final friday = next(DateTime.friday, after: thursday);
    final buddy = demoTechnicians.firstWhere((t) => t.name != p.name).name;
    final replacementTeam =
        'demo-replacement-${thursday.millisecondsSinceEpoch}';
    final inspectionTeam = 'demo-inspection-${friday.millisecondsSinceEpoch}';
    assigned.removeWhere((j) => j.simulated);
    assigned.addAll([
      job(
        'blade_replacement',
        thursday,
        8 * 60,
        const Duration(hours: 5),
        AssignedStatus.isNew,
        teamId: replacementTeam,
      ),
      job(
        'blade_replacement',
        thursday,
        8 * 60,
        const Duration(hours: 5),
        AssignedStatus.isNew,
        assignee: buddy,
        teamId: replacementTeam,
      ),
      job(
        'tower_inspection',
        friday,
        10 * 60,
        const Duration(hours: 2),
        AssignedStatus.planned,
        teamId: inspectionTeam,
      ),
      job(
        'tower_inspection',
        friday,
        10 * 60,
        const Duration(hours: 2),
        AssignedStatus.planned,
        assignee: buddy,
        teamId: inspectionTeam,
      ),
      job(
        'blade_delamination_repair',
        today,
        7 * 60 + 40,
        const Duration(hours: 3),
        AssignedStatus.done,
        doneAt: siteTimeToUtc(today, 10 * 60 + 52),
      ),
      job(
        'tower_inspection',
        today.subtract(const Duration(days: 1)),
        12 * 60,
        const Duration(hours: 2),
        AssignedStatus.done,
        doneAt: siteTimeToUtc(
          today.subtract(const Duration(days: 1)),
          14 * 60 + 5,
        ),
      ),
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
