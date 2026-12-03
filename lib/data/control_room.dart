// The control room: who is working where, until when, and which alerts went
// out. Simulated on the phone for the demo (both roles run on one phone).
//
// Rules kept from the earlier version:
// - Push first. While the phone has no data, an update waits. It goes by SMS
//   only when the phone has been out of contact for 30 minutes, or the
//   climb-down is less than 30 minutes away.
// - An alert that is not confirmed within 5 minutes is escalated to the
//   supervisor. A technician not checked out 15 minutes after "be down by" is
//   reported as overdue.

import 'package:flutter/foundation.dart';

import '../core/engine.dart';
import '../core/format.dart';
import '../core/rules.dart';
import '../core/weather.dart';
import 'demo_clock.dart';
import 'people.dart';
import 'repositories.dart';
import '../core/i18n.dart';

/// Price of one SMS segment to Germany (Twilio list price), for the counter.
const double smsPriceUsd = 0.094;

/// Out of contact this long: a waiting update goes by SMS instead of push.
const Duration syncTimeout = Duration(minutes: 30);

/// An alert not confirmed within this time is escalated.
const Duration replyTimeout = Duration(minutes: 5);

/// Not checked out this long after "be down by": overdue.
const Duration overdueGrace = Duration(minutes: 15);

/// Synthetic storm used by "Simulate new forecast run". The organisers' API
/// is a fixed historical forecast, so a real second run cannot happen here.
const double simulatedLightning = 80; // above every task's limit (25 % or 75 %)
const double simulatedGustIncrease = 5;
const Duration simulatedStormLength = Duration(hours: 2);
const Duration simulatedStormDelay = Duration(minutes: 40);

enum AlertChannel {
  checkIn('Check-in'),
  local('On the phone'),
  push('Push'),
  sms('SMS'),
  reply('Reply'),
  escalation('Escalation'),
  overdue('Overdue'),
  forecast('Forecast run');

  final String label;
  const AlertChannel(this.label);
}

/// What the supervisor sees for a technician on site.
enum TechnicianStatus { ok, climbingDown, noReply, overdue, done }

/// A task a technician has started.
class CheckIn {
  final String id;
  final String technician;
  final String siteId;
  final String siteLabel;
  final String taskId;
  final String taskLabel;
  final DateTime workStart;
  final DateTime workEnd;
  final Duration descent;
  final String? assignedJobId;

  /// True for other technicians added by the demo panel.
  final bool simulated;

  /// Time to be on the ground, as the control room knows it.
  DateTime mustBeDownBy;

  /// Time to be on the ground, as the phone knows it. Differs from
  /// [mustBeDownBy] while an update waits for the phone.
  DateTime phoneDownBy;

  DateTime forecastCheckedAt;
  final String forecastSource;

  DateTime lastSyncAt;
  DateTime? offlineSince;
  DateTime? backOnlineAt;
  DateTime? checkedOutAt;

  /// The alert ringing on the phone (climb-down alarm or forecast change).
  DateTime? alertSince;
  String? alertText;
  DateTime? alertConfirmedAt;
  bool alarmRung;
  bool escalated;
  bool overdueAlerted;

  /// An update waiting for the phone to reconnect.
  String? pendingUpdate;
  DateTime? smsSentAt;
  String? smsText;
  DateTime? smsRepliedAt;

  CheckIn({
    required this.id,
    required this.technician,
    required this.siteId,
    required this.siteLabel,
    required this.taskId,
    required this.taskLabel,
    required this.workStart,
    required this.workEnd,
    required this.descent,
    required this.mustBeDownBy,
    required this.phoneDownBy,
    required this.forecastCheckedAt,
    required this.forecastSource,
    required this.lastSyncAt,
    this.assignedJobId,
    this.simulated = false,
    this.offlineSince,
    this.backOnlineAt,
    this.checkedOutAt,
    this.alertSince,
    this.alertText,
    this.alertConfirmedAt,
    this.alarmRung = false,
    this.escalated = false,
    this.overdueAlerted = false,
    this.pendingUpdate,
    this.smsSentAt,
    this.smsText,
    this.smsRepliedAt,
  });

  bool get active => checkedOutAt == null;

  /// When the climb-down alarm rings: be down by, minus the time to get down.
  DateTime get climbDownAt => phoneDownBy.subtract(descent);

  /// True while an alert rings and nobody has confirmed it.
  bool get alertRinging => alertSince != null && alertConfirmedAt == null;

  TechnicianStatus statusAt(DateTime now) {
    if (!active) return TechnicianStatus.done;
    if (now.isAfter(mustBeDownBy.add(overdueGrace))) return TechnicianStatus.overdue;
    if (escalated && alertRinging) return TechnicianStatus.noReply;
    if (alertConfirmedAt != null) return TechnicianStatus.climbingDown;
    return TechnicianStatus.ok;
  }

  Map<String, dynamic> toJson() {
    String? t(DateTime? d) => d?.toIso8601String();
    return {
      'id': id,
      'technician': technician,
      'siteId': siteId,
      'siteLabel': siteLabel,
      'taskId': taskId,
      'taskLabel': taskLabel,
      'workStart': t(workStart),
      'workEnd': t(workEnd),
      'descentMin': descent.inMinutes,
      'assignedJobId': assignedJobId,
      'simulated': simulated,
      'mustBeDownBy': t(mustBeDownBy),
      'phoneDownBy': t(phoneDownBy),
      'forecastCheckedAt': t(forecastCheckedAt),
      'forecastSource': forecastSource,
      'lastSyncAt': t(lastSyncAt),
      'offlineSince': t(offlineSince),
      'backOnlineAt': t(backOnlineAt),
      'checkedOutAt': t(checkedOutAt),
      'alertSince': t(alertSince),
      'alertText': alertText,
      'alertConfirmedAt': t(alertConfirmedAt),
      'alarmRung': alarmRung,
      'escalated': escalated,
      'overdueAlerted': overdueAlerted,
      'pendingUpdate': pendingUpdate,
      'smsSentAt': t(smsSentAt),
      'smsText': smsText,
      'smsRepliedAt': t(smsRepliedAt),
    };
  }

  factory CheckIn.fromJson(Map<String, dynamic> j) {
    DateTime? t(String k) => j[k] == null ? null : DateTime.parse(j[k] as String).toUtc();
    return CheckIn(
      id: j['id'] as String,
      technician: (j['technician'] ?? j['crew']) as String, // 'crew': older versions
      siteId: j['siteId'] as String,
      siteLabel: j['siteLabel'] as String,
      taskId: j['taskId'] as String,
      taskLabel: j['taskLabel'] as String,
      workStart: t('workStart')!,
      workEnd: t('workEnd')!,
      descent: Duration(minutes: j['descentMin'] as int),
      assignedJobId: j['assignedJobId'] as String?,
      simulated: j['simulated'] as bool,
      mustBeDownBy: t('mustBeDownBy')!,
      phoneDownBy: t('phoneDownBy')!,
      forecastCheckedAt: t('forecastCheckedAt')!,
      forecastSource: j['forecastSource'] as String,
      lastSyncAt: t('lastSyncAt')!,
      offlineSince: t('offlineSince'),
      backOnlineAt: t('backOnlineAt'),
      checkedOutAt: t('checkedOutAt'),
      alertSince: t('alertSince'),
      alertText: j['alertText'] as String?,
      alertConfirmedAt: t('alertConfirmedAt'),
      alarmRung: j['alarmRung'] as bool,
      escalated: j['escalated'] as bool,
      overdueAlerted: j['overdueAlerted'] as bool,
      pendingUpdate: j['pendingUpdate'] as String?,
      smsSentAt: t('smsSentAt'),
      smsText: j['smsText'] as String?,
      smsRepliedAt: t('smsRepliedAt'),
    );
  }
}

class AlertEvent {
  final DateTime at;
  final AlertChannel channel;
  final String? checkInId;
  final String text;
  final double costUsd;

  const AlertEvent(this.at, this.channel, this.text, {this.checkInId, this.costUsd = 0});

  Map<String, dynamic> toJson() => {
        'at': at.toIso8601String(),
        'channel': channel.name,
        'checkInId': checkInId,
        'text': text,
        'cost': costUsd,
      };

  factory AlertEvent.fromJson(Map<String, dynamic> j) => AlertEvent(
        DateTime.parse(j['at'] as String).toUtc(),
        AlertChannel.values.byName(j['channel'] as String),
        j['text'] as String,
        checkInId: j['checkInId'] as String?,
        costUsd: (j['cost'] as num).toDouble(),
      );
}

/// The first step from [from] until [until] where a limit of [task] breaks.
StepCheck? firstBreach(List<WeatherRow> rows, TaskRule task, DateTime from, DateTime until) {
  for (final r in rows) {
    if (r.time.isBefore(from) || !r.time.isBefore(until)) continue;
    final check = checkStep(r, task);
    if (!check.ok) return check;
  }
  return null;
}

/// [rows] with the synthetic storm of "Simulate new forecast run" from [from]:
/// lightning probability 80 % and wind +5 m/s gusts, +2.5 m/s speed, for two hours.
List<WeatherRow> addSyntheticStorm(List<WeatherRow> rows, DateTime from) {
  final until = from.add(simulatedStormLength);
  return [
    for (final r in rows)
      if (r.time.isBefore(from) || !r.time.isBefore(until))
        r
      else
        WeatherRow(time: r.time, values: {
          ...r.values,
          'lpi': simulatedLightning,
          // Wind at every height (wg_10m, wg_100m, ws_100m, …): gusts +5, speed +2.5.
          for (final e in r.values.entries)
            if (e.key.startsWith('wg_')) e.key: e.value + simulatedGustIncrease,
          for (final e in r.values.entries)
            if (e.key.startsWith('ws_')) e.key: e.value + simulatedGustIncrease / 2,
        }),
  ];
}

/// "Lightning probability from 09:50 at Hardegsen. Start climbing down now.
/// Be down by 09:50. Reply OK." Fits one SMS.
String updateSmsText(CheckIn c, StepCheck breach) {
  final hazard = breach.breaches.first.rule.label;
  final text = t('{hazard} from {time} at {site}. Start climbing down now. Be down by {down}. Reply OK.', {
    'hazard': hazard,
    'time': formatClock(breach.time),
    'site': c.siteLabel,
    'down': formatClock(c.mustBeDownBy),
  });
  return text.length <= 160 ? text : '${text.substring(0, 157)}...';
}

/// "New forecast: lightning probability 35 % from 09:50."
String updatePushText(StepCheck breach) {
  final b = breach.breaches.first;
  final value = b.value == null ? '' : ' ${formatNumber(b.value!)}${b.rule.unitSuffix}';
  return t('New forecast: {name}{value} from {time}.',
      {'name': lowerName(b.rule.label), 'value': value, 'time': formatClock(breach.time)});
}

/// The control room, with check-ins and alerts. One instance for the app.
class ControlRoom extends ChangeNotifier {
  final DemoClock clock;
  final ControlRoomRepository repository;

  ControlRoom(this.clock, this.repository);

  List<CheckIn> _checkIns = [];
  List<AlertEvent> _events = [];
  bool _phoneOnline = true;
  int _forecastRun = 1;
  int _nextId = 1;

  List<CheckIn> get checkIns => List.unmodifiable(_checkIns);
  List<AlertEvent> get events => List.unmodifiable(_events);
  List<CheckIn> get active => [for (final c in _checkIns) if (c.active) c];
  bool get phoneOnline => _phoneOnline;
  DateTime get now => clock.now;

  int get smsCount => _events.where((e) => e.channel == AlertChannel.sms).length;
  int get pushCount => _events.where((e) => e.channel == AlertChannel.push).length;
  double get smsCostUsd => _events.fold(0, (sum, e) => sum + e.costUsd);

  /// The active task of [technician] on this phone, if any.
  CheckIn? activeFor(String technician) {
    for (final c in _checkIns) {
      if (c.active && !c.simulated && c.technician == technician) return c;
    }
    return null;
  }

  CheckIn? byId(String id) {
    for (final c in _checkIns) {
      if (c.id == id) return c;
    }
    return null;
  }

  /// Technicians whose alert was escalated or who are overdue.
  List<CheckIn> get needAttention => [
        for (final c in active)
          if (c.statusAt(now) == TechnicianStatus.noReply || c.statusAt(now) == TechnicianStatus.overdue) c,
      ];

  Future<void> load() async {
    try {
      final j = await repository.load();
      if (j == null) return;
      _checkIns = [for (final x in j['checkIns'] as List<dynamic>) CheckIn.fromJson(x as Map<String, dynamic>)];
      _events = [for (final x in j['events'] as List<dynamic>) AlertEvent.fromJson(x as Map<String, dynamic>)];
      _phoneOnline = j['phoneOnline'] as bool;
      _forecastRun = j['forecastRun'] as int;
      _nextId = j['nextId'] as int;
    } on Object {
      // Start empty when the saved state is from an older version.
    }
    phoneDataOff = !_phoneOnline;
  }

  Future<void> _save() async {
    notifyListeners();
    await repository.save({
      'checkIns': [for (final c in _checkIns) c.toJson()],
      'events': [for (final e in _events.take(200)) e.toJson()],
      'phoneOnline': _phoneOnline,
      'forecastRun': _forecastRun,
      'nextId': _nextId,
    });
  }

  /// A simulated SMS from the technician's phone, e.g. to their site
  /// manager. Logged with its cost like the app's own SMS alerts.
  Future<void> sendSms(String to, String text) async {
    _log(AlertChannel.sms, 'To $to: $text', cost: smsPriceUsd);
    notifyListeners();
    await _save();
  }

  void _log(AlertChannel channel, String text, {CheckIn? c, double cost = 0}) {
    _events.insert(0, AlertEvent(now, channel, text, checkInId: c?.id, costUsd: cost));
  }

  /// Starts a task from a Go (or a Delay's later slot). The demo clock jumps
  /// to the start of the work, so the countdown is meaningful.
  Future<CheckIn> checkIn(
    Assessment a,
    ForecastSnapshot snapshot, {
    required String technician,
    required Duration descent,
    String? assignedJobId,
  }) async {
    final slot = a.workSlot;
    if (slot == null) throw StateError('A No-Go has no work slot to start.');
    if (now.isBefore(slot.start)) clock.jumpTo(slot.start);
    final c = CheckIn(
      id: 'c${_nextId++}',
      technician: technician,
      siteId: a.site.id,
      siteLabel: a.site.label,
      taskId: a.task.id,
      taskLabel: a.task.name,
      workStart: slot.start,
      workEnd: slot.end,
      descent: descent,
      assignedJobId: assignedJobId,
      mustBeDownBy: slot.end,
      phoneDownBy: slot.end,
      // Demo time of the check, so "forecast is N min old" makes sense.
      forecastCheckedAt: now,
      forecastSource: snapshot.sourceLabel,
      lastSyncAt: now,
      offlineSince: _phoneOnline ? null : now,
    );
    _checkIns.insert(0, c);
    _log(
      AlertChannel.checkIn,
      _phoneOnline
          ? '$technician started ${c.taskLabel} at ${c.siteLabel}, down by ${formatClock(c.mustBeDownBy)}.'
          : '$technician started ${c.taskLabel}; the check-in waits for a connection.',
      c: c,
    );
    tick();
    await _save();
    return c;
  }

  Future<CheckIn> checkOut(String id) async {
    final c = byId(id)!;
    c.checkedOutAt = now;
    _log(AlertChannel.checkIn, '${c.technician} is down safely and checked out of ${c.taskLabel}.', c: c);
    await _save();
    return c;
  }

  /// The technician confirmed the alert (tap, volume up, voice or SMS "OK").
  Future<void> confirmAlert(String id) async {
    final c = byId(id)!;
    if (!c.alertRinging) return;
    c.alertConfirmedAt = now;
    _log(
      AlertChannel.reply,
      '${c.technician} confirmed: climbing down. Supervisor informed (simulated).',
      c: c,
    );
    await _save();
  }

  /// Undo within 10 s of "Start task": the check-in is taken back.
  Future<void> cancelCheckIn(String id) async {
    final c = byId(id)!;
    _checkIns.remove(c);
    _log(AlertChannel.checkIn, '${c.technician} cancelled ${c.taskLabel} right after starting.');
    await _save();
  }

  /// The technician said "help", "stuck", "hurt"…: escalate now, no waiting.
  Future<void> reportProblem(String id, String said) async {
    final c = byId(id)!;
    c.escalated = true;
    _log(
      AlertChannel.escalation,
      '${c.technician} reported a problem by voice ("$said"). Site manager: call them on the site radio now.',
      c: c,
    );
    await _save();
  }

  /// Help asked from the assistant with no task running.
  Future<void> helpRequest(String who, String reason) async {
    _log(AlertChannel.escalation, '$who asked for help from the assistant ("$reason"). Site manager: call them now.');
    await _save();
  }

  /// The technician asked for more time. The answer is always the engine's
  /// "be down by"; the site manager is told.
  Future<void> moreTimeAsked(String id, int? minutes, {required bool weatherHolds}) async {
    final c = byId(id)!;
    _log(
      AlertChannel.reply,
      '${c.technician} asked for ${minutes == null ? 'more time' : '$minutes more min'}. '
      '${weatherHolds ? 'The weather holds longer, but' : 'The weather does not allow it, so'} '
      'they must be down by ${formatClock(c.phoneDownBy)}. Treated as confirmed.',
      c: c,
    );
    await confirmAlert(id);
  }

  /// The technician answered the SMS with OK.
  Future<void> replySms(String id) async {
    final c = byId(id)!;
    c.smsRepliedAt = now;
    c.lastSyncAt = now;
    _log(AlertChannel.reply, '${c.technician} replied OK by SMS.', c: c);
    await confirmAlert(id);
    await _save();
  }

  Future<void> setPhoneOnline(bool online) async {
    if (online == _phoneOnline) return;
    _phoneOnline = online;
    phoneDataOff = !online;
    for (final c in active) {
      if (c.simulated) continue;
      if (online) {
        c.offlineSince = null;
        c.backOnlineAt = now;
        c.forecastCheckedAt = now;
        _log(AlertChannel.checkIn, '${c.technician} is back online.', c: c);
      } else {
        c.offlineSince = now;
        c.backOnlineAt = null;
      }
    }
    tick();
    await _save();
  }

  Future<void> advanceClock(Duration d) async {
    clock.advance(d);
    tick();
    await _save();
  }

  void _startAlert(CheckIn c, String text) {
    c.alertSince = now;
    c.alertText = text;
    c.alertConfirmedAt = null;
    c.escalated = false;
  }

  /// The phone learns of an update: by push, by SMS, or on reconnect.
  void _phoneLearns(CheckIn c, String text) {
    c.phoneDownBy = c.mustBeDownBy;
    c.alarmRung = true;
    _startAlert(c, text);
  }

  void _sendSms(CheckIn c, String text) {
    c.pendingUpdate = null;
    c.smsSentAt = now;
    c.smsText = text;
    c.smsRepliedAt = null;
    _log(AlertChannel.sms, 'To ${c.technician}: $text', c: c, cost: smsPriceUsd);
    _phoneLearns(c, text);
  }

  bool _mustTextNow(CheckIn c) =>
      now.difference(c.lastSyncAt) > syncTimeout || !c.climbDownAt.isAfter(now.add(syncTimeout));

  /// Runs the time-based rules: waiting updates, the climb-down alarm,
  /// escalation and overdue. Called every few seconds by the app.
  void tick() {
    var changed = false;
    for (final c in active) {
      if (c.simulated) continue;
      if (_phoneOnline) c.lastSyncAt = now;

      final pending = c.pendingUpdate;
      if (pending != null) {
        if (_phoneOnline) {
          c.pendingUpdate = null;
          _log(AlertChannel.push, 'Delivered on reconnect: $pending', c: c);
          _phoneLearns(c, pending);
          changed = true;
        } else if (_mustTextNow(c)) {
          _sendSms(c, pending);
          changed = true;
        }
      }

      // The climb-down alarm is set on the phone, so it rings without signal.
      if (!c.alarmRung && !now.isBefore(c.climbDownAt)) {
        c.alarmRung = true;
        _startAlert(c, 'Climb-down alarm. Be down by ${formatClock(c.phoneDownBy)}.');
        _log(AlertChannel.local, '${c.technician}: climb-down alarm rang on the phone.', c: c);
        changed = true;
      }

      final since = c.alertSince;
      if (c.alertRinging && !c.escalated && since != null && now.difference(since) >= replyTimeout) {
        c.escalated = true;
        _log(
          AlertChannel.escalation,
          'No confirmation from ${c.technician} in ${replyTimeout.inMinutes} min. '
          'Supervisor: call them on the site radio.',
          c: c,
        );
        changed = true;
      }

      if (!c.overdueAlerted && now.isAfter(c.mustBeDownBy.add(overdueGrace))) {
        c.overdueAlerted = true;
        _log(
          AlertChannel.overdue,
          '${c.technician} has not checked out ${overdueGrace.inMinutes} min after '
          '"be down by" ${formatClock(c.mustBeDownBy)}. Supervisor alerted.',
          c: c,
        );
        changed = true;
      }
    }
    if (changed) _save();
  }

  /// Applies a new forecast run to the active tasks. A task is alerted only
  /// when the run breaks a limit before its "be down by" time.
  Future<({int checked, int worse})> applyForecastRun({
    required List<WeatherRow>? Function(CheckIn c) rowsFor,
    required TaskRule? Function(CheckIn c) taskFor,
  }) async {
    _forecastRun++;
    var worse = 0;
    final checked = [for (final c in active) if (!c.simulated) c];
    for (final c in checked) {
      final rows = rowsFor(c);
      final task = taskFor(c);
      if (rows == null || task == null) continue;
      if (_phoneOnline) c.forecastCheckedAt = now;
      final breach = firstBreach(rows, task, now, c.mustBeDownBy);
      if (breach == null) continue;
      worse++;
      c.mustBeDownBy = breach.time;
      if (_phoneOnline) {
        final text = updatePushText(breach);
        _log(AlertChannel.push, 'To ${c.technician}: $text', c: c);
        _phoneLearns(c, text);
      } else {
        final text = updateSmsText(c, breach);
        if (_mustTextNow(c)) {
          _sendSms(c, text);
        } else {
          c.pendingUpdate = text;
          _log(
            AlertChannel.push,
            'Queued for ${c.technician}: no data since ${formatClock(c.lastSyncAt)}. '
            'Goes by SMS at ${formatClock(c.lastSyncAt.add(syncTimeout))} at the latest.',
            c: c,
          );
        }
      }
    }
    _log(
      AlertChannel.forecast,
      'Forecast run $_forecastRun (simulated): ${checked.length} active task(s) re-checked, $worse affected.',
    );
    tick();
    await _save();
    return (checked: checked.length, worse: worse);
  }

  /// Adds two demo technicians for the Technicians tab (clearly simulated):
  /// one working, one checked out.
  Future<void> seedOtherTechnicians(Site site, Map<String, TaskRule> tasks) async {
    String label(String id, String fallback) => tasks[id]?.label ?? fallback;
    final t = now;
    _checkIns.add(CheckIn(
      id: 'c${_nextId++}',
      technician: demoTechnicians[0].name,
      siteId: site.id,
      siteLabel: site.label,
      taskId: 'tower_inspection',
      taskLabel: label('tower_inspection', 'Tower inspection'),
      workStart: t.subtract(const Duration(hours: 1)),
      workEnd: t.add(const Duration(hours: 3)),
      descent: const Duration(minutes: 20),
      mustBeDownBy: t.add(const Duration(hours: 3)),
      phoneDownBy: t.add(const Duration(hours: 3)),
      forecastCheckedAt: t,
      forecastSource: 'Simulated',
      lastSyncAt: t,
      simulated: true,
    ));
    _checkIns.add(CheckIn(
      id: 'c${_nextId++}',
      technician: demoTechnicians[2].name,
      siteId: site.id,
      siteLabel: site.label,
      taskId: 'site_access',
      taskLabel: label('site_access', 'Site access'),
      workStart: t.subtract(const Duration(hours: 2)),
      workEnd: t.subtract(const Duration(minutes: 30)),
      descent: const Duration(minutes: 20),
      mustBeDownBy: t.subtract(const Duration(minutes: 30)),
      phoneDownBy: t.subtract(const Duration(minutes: 30)),
      forecastCheckedAt: t,
      forecastSource: 'Simulated',
      lastSyncAt: t,
      simulated: true,
      checkedOutAt: t.subtract(const Duration(minutes: 45)),
    ));
    await _save();
  }

  Future<void> reset() async {
    _checkIns = [];
    _events = [];
    _forecastRun = 1;
    await _save();
  }
}
