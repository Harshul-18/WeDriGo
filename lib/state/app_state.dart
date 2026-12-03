import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

import '../ai/agent.dart';
import '../ai/on_device_ai.dart';
import '../core/config.dart';
import '../core/technicians.dart';
import '../ai/interfaces.dart' show FormGuess;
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

  const WeekResult(this.site, this.task, this.days, this.snapshot);

  /// The earliest clean Go (no value close to a limit, no weather turning
  /// right after), else the earliest Go, else the earliest Delay.
  DayResult? get bestDay {
    bool clean(DayResult d) => !d.assessment!.caution && d.turn == null;
    final checked = [for (final d in days) if (d.assessment != null) d];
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
    if (a.decision == Decision.delay) return 'No Go day; earliest day with a later start';
    if (!a.caution && b.turn == null) return 'Earliest day with no warnings';
    return 'Earliest Go day; every day has a warning';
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

  /// Damage reports from technicians (Assistant: a photo or words).
  List<DamageReport> damageReports = [];

  /// Reports for the manager shown now: those addressed to them, and those
  /// from a technician who has not chosen a site manager. Newest first.
  List<DamageReport> get myDamageReports => [
        for (final r in damageReports.reversed)
          if (r.managerName == profile?.name || !demoManagers.any((m) => m.name == r.managerName)) r,
      ];

  /// The red number on the manager's Assistant tab.
  int get newDamageReportCount => myDamageReports.where((r) => !r.seen).length;

  Future<DamageReport> addDamageReport({
    required Site site,
    required String component,
    required String damage,
    required String severity,
    TaskRule? task,
    Uint8List? photo,
  }) async {
    final me = profile?.name ?? 'Technician';
    final r = DamageReport(
      id: 'd${clock.now.millisecondsSinceEpoch}',
      technician: me,
      managerName: managerName,
      siteId: site.id,
      siteLabel: site.label,
      component: component,
      damage: damage,
      severity: severity,
      taskLabel: task?.label,
      sentAt: clock.now,
      photo: photo == null ? null : base64Encode(photo),
    );
    damageReports.add(r);
    // The repair goes to the manager's Jobs this week as a draft.
    if (task != null) addWeekJob(task, site, note: "From $me's damage report: ${r.summary}");
    await DamageReport.save(damageReports);
    notifyListeners();
    return r;
  }

  Future<void> markDamageReportsSeen() async {
    if (newDamageReportCount == 0) return;
    for (final r in myDamageReports) {
      r.seen = true;
    }
    await DamageReport.save(damageReports);
    notifyListeners();
  }

  Future<void> saveRepairNote(DamageReport r, String note) async {
    r.repairNote = note;
    await DamageReport.save(damageReports);
    notifyListeners();
  }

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

  /// The organisers' 12 test scenarios.
  List<Scenario> scenarios = [];

  /// Technicians the week planner can give jobs to: the demo technicians
  /// and the technician on this phone. Everyone can do every task.
  List<Technician> get technicians => [
        for (final name in {phoneTechnician, for (final p in demoTechnicians) p.name}) Technician(name),
      ];

  /// The forecast copy behind the last check, for the "Forecast updated" line.
  ForecastSnapshot? lastSnapshot;

  /// The task just finished, shown on the "Task finished" screen.
  CheckIn? finished;

  /// The SMS the technician has already opened.
  DateTime? smsOpenedFor;

  Timer? _ticker;

  static const _siteKey = 'site';
  static const _languageKey = 'language';
  static const _taskKey = 'plan_task';
  static const _alarmAskedKey = 'alarm_permission_asked';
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
    try {
      state.scenarios = parseScenariosCsv(await rootBundle.loadString('assets/scenarios.csv'));
    } on Object {
      // The app works without the scenario list.
    }
    state.profile = await state.profiles.load();
    final other = prefs.getString(_otherProfileKey);
    if (other != null) state.otherProfile = Profile.tryFromJson(jsonDecode(other) as Map<String, dynamic>);
    state.assigned = await state.jobsRepository.load();
    state.languageChoice = prefs.getString(_languageKey) ?? 'phone';
    state._applyLanguage();
    state.weekRequests = await WeekRequest.load();
    state.damageReports = await DamageReport.load();

    final today = clock.today;
    // The last task picked comes back after a restart, if this role has it.
    final savedTask = prefs.getString(_taskKey);
    state.developerMode = prefs.getBool(_developerModeKey) ?? false;
    state.form = PlanForm(
      siteId: firstSite.id,
      day: today.add(const Duration(days: 1)),
      startMinutes: 8 * 60,
      taskId: state.planTasks.any((t) => t.id == savedTask) ? savedTask : null,
    );

    room.addListener(state.notifyListeners);
    state.ai.addListener(state.notifyListeners);
    unawaited(state.ai.init()); // checks the phone and the model in the background
    clock.addListener(state.notifyListeners);
    log.addListener(state.notifyListeners);
    state._ticker = Timer.periodic(const Duration(seconds: 5), (_) => room.tick());
    return state;
  }

  bool _disposed = false;

  @override
  void dispose() {
    if (_disposed) return; // the app and a test may both call this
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
      final m = demoManagers.firstWhere((m) => m.name == from.managerName, orElse: () => demoManagers.first);
      return Profile(name: m.name, phone: m.phone, role: Role.manager);
    }
    final name = from.name == Profile.demo.name ? 'Sam Test' : Profile.demo.name;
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
    assistant.clear(); // the other person's chat is not theirs
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_otherProfileKey, jsonEncode(p.toJson()));
    await saveProfile(next);
    if (!planTasks.any((t) => t.id == form.taskId)) update(() => form.taskId = null);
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
    // "Tomorrow" was read against today's clock; a site change can move the
    // demo clock, so keep the day relative to it.
    final offset = guess.day?.difference(clock.today);
    if (guess.siteId != null && guess.siteId != form.siteId) changeSite(guess.siteId!);
    final site = siteById(form.siteId);
    if (guess.taskId != null && guess.taskId != form.taskId && planTasks.any((t) => t.id == guess.taskId)) {
      form.taskId = guess.taskId;
      SharedPreferences.getInstance().then((prefs) => prefs.setString(_taskKey, guess.taskId!)).ignore();
    }
    if (offset != null) form.day = site.clampDay(clock.today.add(offset));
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
    // No yellow warning on a No-Go: the verdict already says do not work.
    final warning = a.decision == Decision.noGo
        ? null
        : yellowWarningStep(
            rows: snapshot.rows,
            task: task,
            plannedStart: a.plannedStart,
            required: need,
            now: now,
          );
    TimeSlot? suggested;
    String? suggestionError;
    if (warning != null) {
      // Search the next 7 days for a safe start, within working hours only
      // (08:00–17:00 UTC, challenge details §3.3).
      final firstDay = day.add(const Duration(days: 1));
      final lastDay = day.add(const Duration(days: 7));
      try {
        final later = await loadForecast(
          site: site,
          from: workStart(firstDay),
          to: workEnd(lastDay),
          variables: rules.variables,
          cache: cache,
        );
        for (var d = firstDay; !d.isAfter(lastDay) && suggested == null; d = d.add(const Duration(days: 1))) {
          suggested = rescheduleSlot(rows: later.rows, task: task, from: workStart(d), to: workEnd(d), required: need, now: now);
        }
      } on Object {
        // Offline, the phone only has the forecast for the checked day.
        suggestionError = 'no forecast for those days on this phone';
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
    form
      ..day = siteDay(slot.start)
      ..startMinutes = siteMinutes(slot.start);
    notifyListeners();
    return checkTechnicianForm();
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

  /// Checks the Plan form for the technician. Needs a task.
  Future<CheckResult> checkTechnicianForm() => runCheck(
        site: siteById(form.siteId),
        task: planTask!,
        day: form.day,
        startMinutes: form.startMinutes,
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
    // 4 h past the last working day, to see weather that turns right after
    // a late slot.
    DayResult dayResult(ForecastSnapshot snapshot, DateTime d) {
      final a = assessDay(snapshot, site, task, d);
      if (a == null) return DayResult(d, null);
      return DayResult(d, a, turn: a.workSlot == null ? null : weatherTurnAfter(rows: snapshot.rows, task: task, slot: a.workSlot!));
    }

    try {
      final snapshot = await loadForecast(
        site: site,
        from: workStart(days.first),
        to: workEnd(days.last).add(yellowWarningMargin),
        variables: rules.variables,
        cache: cache,
      );
      return WeekResult(site, task, [for (final d in days) dayResult(snapshot, d)], snapshot);
    } on NoForecastData {
      rethrow;
    } on Object {
      // Offline: each day from a saved copy that covers it; days without one
      // show "no data".
      ForecastSnapshot? first;
      final results = <DayResult>[];
      for (final d in days) {
        final cached = await cache.findCovering(site.id, workStart(d), workEnd(d), rules.variables);
        first ??= cached;
        results.add(cached == null ? DayResult(d, null) : dayResult(cached, d));
      }
      if (first == null) rethrow;
      return WeekResult(site, task, results, first);
    }
  }

  /// Working hours on [day], 08:00 to 17:00 UTC (challenge details §3.3).
  static DateTime workStart(DateTime day) => DateTime.utc(day.year, day.month, day.day, workStartUtcHour);
  static DateTime workEnd(DateTime day) => DateTime.utc(day.year, day.month, day.day, workEndUtcHour);

  /// One day within working hours. Go when a full window starts at the start
  /// of working hours, Delay when it starts later that day, else No-Go. A
  /// whole-period task needs the whole working period: Go or No-Go only.
  Assessment? assessDay(ForecastSnapshot snapshot, Site site, TaskRule task, DateTime day) {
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
      taskLabel: a.task.name,
      start: slot.start,
      end: slot.end,
      from: '${siteManagerOf(profile).name}, site manager',
      assignedAt: clock.now,
      simulated: simulated,
    );
    assigned.add(job);
    await jobsRepository.save(assigned);
    // A job for this task and site answers the technician's request.
    for (final r in openWeekRequests) {
      if (r.technician == person && r.taskId == a.task.id && r.siteId == a.site.id) await closeWeekRequest(r);
    }
    notifyListeners();
    return job;
  }

  // ------------------------------------------------------- Week requests

  /// Requests from technicians after a No-Go ("check the week").
  List<WeekRequest> weekRequests = [];

  /// The request the manager is working on: its technician is picked first
  /// in the assign sheet.
  WeekRequest? openedRequest;

  /// Open requests, to any manager.
  List<WeekRequest> get openWeekRequests => [for (final r in weekRequests) if (r.open) r];

  /// Open requests for the manager shown now: those addressed to them, and
  /// those from a technician who has not chosen a site manager.
  List<WeekRequest> get myWeekRequests => [
        for (final r in openWeekRequests)
          if (r.managerName == profile?.name || !demoManagers.any((m) => m.name == r.managerName)) r,
      ];

  /// Technician, after a No-Go: asks the site manager to check the week for
  /// this task and send a job. Returns false if the same request is open.
  Future<bool> askManagerToCheckWeek(Assessment a) async {
    final me = profile?.name ?? '';
    final day = siteDay(a.plannedStart);
    if (openWeekRequests.any((r) => r.technician == me && r.taskId == a.task.id && r.siteId == a.site.id && r.day == day)) {
      return false;
    }
    weekRequests.add(WeekRequest(
      id: 'w${clock.now.millisecondsSinceEpoch}-${weekRequests.length}',
      technician: me,
      managerName: managerName,
      siteId: a.site.id,
      siteLabel: a.site.label,
      taskId: a.task.id,
      taskLabel: a.task.label,
      day: day,
      sentAt: clock.now,
    ));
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
      form.day = site.clampDay(r.day.isBefore(clock.today) ? clock.today : r.day);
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
      taskLabel: a.task.label,
      start: slot.start,
      end: slot.end,
      from: 'You',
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
  List<String> get assignablePeople => [for (final t in demoTechnicians) t.name, phoneTechnician];

  /// Example week for the Schedule tab: each demo technician gets jobs on
  /// days where the weather fits the task, so the plan can be explained.
  /// Labelled as simulated.
  Future<int> seedDemoWeek() async {
    final site = siteById(form.siteId);
    final from = weekFrom; // the first day the Schedule shows
    assigned.removeWhere((j) => j.simulated && j.assignee != phoneTechnician);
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
      final week = await checkDays(site, task, from, managerDays);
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
    );
  }

  /// Tasks this technician finished that did not come from the manager.
  List<CheckIn> get myFinishedChecks => [
        for (final c in room.checkIns)
          if (!c.active && !c.simulated && c.technician == profile?.name && c.assignedJobId == null) c,
      ];

  // --------------------------------------------------------------- Scenarios

  /// Fills the Plan form for [s]: its role, site, task and date, with the
  /// demo clock at 06:00 UTC on date_ini. The screen then runs the check.
  Future<void> applyScenario(Scenario s) async {
    clock.jumpTo(siteTimeToUtc(s.dateIni, 6 * 60));
    await setRole(s.role);
    update(() {
      form
        ..siteId = siteById(s.siteId).id
        ..taskId = s.taskId
        ..day = s.dateIni
        ..startMinutes = workStartMinutes;
    });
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
          final week = await checkDays(site, task, s.dateIni, s.days);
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

  /// Days a technician is not available this week (name → days), e.g. from the assistant.
  Map<String, Set<DateTime>> technicianOff = {};

  void setTechnicianOff(String name, DateTime day) {
    technicianOff.putIfAbsent(name, () => {}).add(day);
    notifyListeners();
  }

  void addWeekJob(TaskRule task, Site site, {DateTime? earliest, DateTime? deadline, String? note}) {
    weekJobs.add(WeekJob(
      id: 'w${_jobCounter++}',
      task: task,
      site: site,
      earliest: earliest,
      deadline: deadline,
      note: note,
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
      technicians: technicians,
      rowsBySite: {for (final e in weekForecasts.entries) e.key: e.value.rows},
      fromDay: from,
      siteAccess: rules.tasks[siteAccessTaskId],
      technicianOff: technicianOff,
      // Jobs already given by hand (Schedule tab, Assign) stay where they are.
      busy: {
        for (final j in assigned)
          if (j.status != AssignedStatus.done) j.assignee: [
            for (final k in assigned)
              if (k.assignee == j.assignee && k.status != AssignedStatus.done) TimeSlot(k.start, k.end),
          ],
      },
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

  /// Technicians with the skill that are free for [p]'s slot (travel time included).
  List<String> freeTechniciansFor(PlacedJob p) {
    final plan = weekPlan;
    if (plan == null) return const [];
    return [
      for (final c in technicians)
        if (c.name != p.technician &&
            c.canDo(p.job.task.id) &&
            busyReason(c.name, p.slot) == null &&
            !plan.placed.any((o) {
              if (o == p || o.technician != c.name) return false;
              final gap = o.job.site.id == p.job.site.id ? Duration.zero : travelBetweenSites;
              return TimeSlot(o.slot.start.subtract(gap), o.slot.end.add(gap)).overlaps(p.slot);
            }))
          c.name,
    ];
  }

  void changeTechnician(PlacedJob p, String name) {
    final plan = weekPlan;
    if (plan == null) return;
    final i = plan.placed.indexOf(p);
    if (i >= 0) plan.placed[i] = PlacedJob(p.job, name, p.slot);
    notifyListeners();
  }

  void removePlaced(PlacedJob p) {
    weekPlan?.placed.remove(p);
    weekJobs.remove(p.job);
    notifyListeners();
  }

  /// Gives every scheduled block to its technician: it shows in their My jobs.
  /// The block is the safe (Go) window the planner found, never a time
  /// where the weather says Delay.
  Future<int> assignAll() async {
    final plan = weekPlan;
    if (plan == null) return 0;
    for (final p in plan.placed) {
      assigned.add(AssignedJob(
        id: 'p${clock.now.millisecondsSinceEpoch}-${p.job.id}',
        assignee: p.technician,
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
        taskLabel: task.name,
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
    damageReports = [];
    await DamageReport.save(damageReports);
    weekJobs = [];
    weekPlan = null;
    assistant.clear();
    await room.reset();
    finished = null;
    smsOpenedFor = null;
    await alarm.cancel();
    notifyListeners();
  }
}
