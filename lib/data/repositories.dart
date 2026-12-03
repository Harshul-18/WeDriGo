// Storage for jobs, check-ins and alerts.
//
// In this prototype everything is stored on the phone and both roles run on
// one phone. Each store is behind a small interface so a real backend (a
// Worker with a database, push via FCM, SMS via Twilio) can replace the local
// version later without touching the screens.

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../core/rules.dart' show Role;

/// The user of this phone: one person with one role.
///
/// A technician also names their site manager. Jobs and check-ins belong to
/// one person (by name). Groups of people could be added later as another
/// kind of assignee; nothing here assumes there are none.
class Profile {
  final String name;
  final String phone;
  final Role role;

  /// Technician only: the site manager they report to. Empty for a manager.
  final String managerName;
  final String managerPhone;

  const Profile({
    required this.name,
    required this.phone,
    required this.role,
    this.managerName = '',
    this.managerPhone = '',
  });

  /// Test values: filled in on the setup screen, and used when a screen
  /// needs a profile before setup is done.
  static const demo = Profile(name: 'Alex Test', phone: '+49 151 0000 0002', role: Role.technician);

  Profile copyWith({Role? role}) => Profile(
        name: name,
        phone: phone,
        role: role ?? this.role,
        managerName: managerName,
        managerPhone: managerPhone,
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        'phone': phone,
        'role': role.name,
        'managerName': managerName,
        'managerPhone': managerPhone,
      };

  /// Null for a profile saved before roles were part of setup, so the
  /// setup runs again.
  static Profile? tryFromJson(Map<String, dynamic> j) {
    final role = j['role'];
    if (role is! String) return null;
    return Profile(
      name: j['name'] as String,
      phone: j['phone'] as String,
      role: Role.values.byName(role),
      managerName: j['managerName'] as String? ?? '',
      managerPhone: j['managerPhone'] as String? ?? '',
    );
  }
}

enum AssignedStatus { isNew, planned, done }

/// A job a site manager gave to one person ([assignee], their name).
/// A technician's No-Go sent to their site manager: "check the week for
/// this task and send me a job". Kept on this phone, like jobs.
class WeekRequest {
  final String id;
  final String technician;
  final String managerName;
  final String siteId;
  final String siteLabel;
  final String taskId;
  final String taskLabel;

  /// The local day the technician wanted; the manager's week starts here.
  final DateTime day;
  final DateTime sentAt;

  /// Set when the manager sends the technician a job or dismisses it.
  DateTime? closedAt;

  WeekRequest({
    required this.id,
    required this.technician,
    required this.managerName,
    required this.siteId,
    required this.siteLabel,
    required this.taskId,
    required this.taskLabel,
    required this.day,
    required this.sentAt,
    this.closedAt,
  });

  bool get open => closedAt == null;

  Map<String, dynamic> toJson() => {
        'id': id,
        'technician': technician,
        'managerName': managerName,
        'siteId': siteId,
        'siteLabel': siteLabel,
        'taskId': taskId,
        'taskLabel': taskLabel,
        'day': day.toIso8601String(),
        'sentAt': sentAt.toIso8601String(),
        'closedAt': closedAt?.toIso8601String(),
      };

  factory WeekRequest.fromJson(Map<String, dynamic> j) => WeekRequest(
        id: j['id'] as String,
        technician: j['technician'] as String,
        managerName: j['managerName'] as String,
        siteId: j['siteId'] as String,
        siteLabel: j['siteLabel'] as String,
        taskId: j['taskId'] as String,
        taskLabel: j['taskLabel'] as String,
        day: DateTime.parse(j['day'] as String).toUtc(),
        sentAt: DateTime.parse(j['sentAt'] as String).toUtc(),
        closedAt: j['closedAt'] == null ? null : DateTime.parse(j['closedAt'] as String).toUtc(),
      );

  static const _key = 'week_requests';

  static Future<List<WeekRequest>> load() async {
    final raw = (await SharedPreferences.getInstance()).getString(_key);
    if (raw == null) return [];
    try {
      return [for (final x in jsonDecode(raw) as List<dynamic>) WeekRequest.fromJson(x as Map<String, dynamic>)];
    } on Object {
      return [];
    }
  }

  static Future<void> save(List<WeekRequest> all) async =>
      (await SharedPreferences.getInstance()).setString(_key, jsonEncode([for (final r in all) r.toJson()]));
}

/// A technician's damage report from the Assistant (a photo or words), for
/// their site manager. Kept on this phone, like jobs.
class DamageReport {
  final String id;
  final String technician;
  final String managerName;
  final String siteId;
  final String siteLabel;

  /// "Blade", "crack", "low" | "medium" | "high" | "unknown": the AI's
  /// suggestion, which a person checks.
  final String component;
  final String damage;
  final String severity;

  /// The repair job drafted from it, if any.
  final String? taskLabel;
  final DateTime sentAt;

  /// The photo as base64 JPEG, if the report came with one.
  final String? photo;

  /// True once the manager opened it.
  bool seen;

  /// The manager's "repair done?" note, from a photo after the repair.
  String? repairNote;

  DamageReport({
    required this.id,
    required this.technician,
    required this.managerName,
    required this.siteId,
    required this.siteLabel,
    required this.component,
    required this.damage,
    required this.severity,
    required this.sentAt,
    this.taskLabel,
    this.photo,
    this.seen = false,
    this.repairNote,
  });

  /// "Blade: crack (severity medium)".
  String get summary => '$component: $damage (severity $severity)';

  Map<String, dynamic> toJson() => {
        'id': id,
        'technician': technician,
        'managerName': managerName,
        'siteId': siteId,
        'siteLabel': siteLabel,
        'component': component,
        'damage': damage,
        'severity': severity,
        'taskLabel': taskLabel,
        'sentAt': sentAt.toIso8601String(),
        'photo': photo,
        'seen': seen,
        'repairNote': repairNote,
      };

  factory DamageReport.fromJson(Map<String, dynamic> j) => DamageReport(
        id: j['id'] as String,
        technician: j['technician'] as String,
        managerName: j['managerName'] as String,
        siteId: j['siteId'] as String,
        siteLabel: j['siteLabel'] as String,
        component: j['component'] as String,
        damage: j['damage'] as String,
        severity: j['severity'] as String,
        taskLabel: j['taskLabel'] as String?,
        sentAt: DateTime.parse(j['sentAt'] as String).toUtc(),
        photo: j['photo'] as String?,
        seen: j['seen'] as bool? ?? false,
        repairNote: j['repairNote'] as String?,
      );

  static const _key = 'damage_reports';

  static Future<List<DamageReport>> load() async {
    final raw = (await SharedPreferences.getInstance()).getString(_key);
    if (raw == null) return [];
    try {
      return [for (final x in jsonDecode(raw) as List<dynamic>) DamageReport.fromJson(x as Map<String, dynamic>)];
    } on Object {
      return [];
    }
  }

  static Future<void> save(List<DamageReport> all) async =>
      (await SharedPreferences.getInstance()).setString(_key, jsonEncode([for (final r in all) r.toJson()]));
}

class AssignedJob {
  final String id;
  final String assignee;
  final String siteId;
  final String siteLabel;
  final String taskId;
  final String taskLabel;
  final DateTime start;
  final DateTime end;
  final String from;
  final DateTime assignedAt;
  AssignedStatus status;
  DateTime? doneAt;

  /// True for example jobs added by the demo panel.
  final bool simulated;

  AssignedJob({
    required this.id,
    required this.assignee,
    required this.siteId,
    required this.siteLabel,
    required this.taskId,
    required this.taskLabel,
    required this.start,
    required this.end,
    required this.from,
    required this.assignedAt,
    this.status = AssignedStatus.isNew,
    this.doneAt,
    this.simulated = false,
  });

  Duration get needs => end.difference(start);

  Map<String, dynamic> toJson() => {
        'id': id,
        'assignee': assignee,
        'siteId': siteId,
        'siteLabel': siteLabel,
        'taskId': taskId,
        'taskLabel': taskLabel,
        'start': start.toIso8601String(),
        'end': end.toIso8601String(),
        'from': from,
        'assignedAt': assignedAt.toIso8601String(),
        'status': status.name,
        'doneAt': doneAt?.toIso8601String(),
        'simulated': simulated,
      };

  factory AssignedJob.fromJson(Map<String, dynamic> j) => AssignedJob(
        id: j['id'] as String,
        // 'crew' is what older versions saved.
        assignee: (j['assignee'] ?? j['crew']) as String,
        siteId: j['siteId'] as String,
        siteLabel: j['siteLabel'] as String,
        taskId: j['taskId'] as String,
        taskLabel: j['taskLabel'] as String,
        start: DateTime.parse(j['start'] as String).toUtc(),
        end: DateTime.parse(j['end'] as String).toUtc(),
        from: j['from'] as String,
        assignedAt: DateTime.parse(j['assignedAt'] as String).toUtc(),
        status: AssignedStatus.values.byName(j['status'] as String),
        doneAt: j['doneAt'] == null ? null : DateTime.parse(j['doneAt'] as String).toUtc(),
        simulated: j['simulated'] as bool? ?? false,
      );
}

/// Where the profile is kept.
abstract class ProfileRepository {
  Future<Profile?> load();
  Future<void> save(Profile profile);
  Future<void> clear();
}

/// Where assigned jobs are kept.
abstract class JobsRepository {
  Future<List<AssignedJob>> load();
  Future<void> save(List<AssignedJob> jobs);
}

/// Where the control room keeps check-ins and alerts, as one JSON document.
abstract class ControlRoomRepository {
  Future<Map<String, dynamic>?> load();
  Future<void> save(Map<String, dynamic> state);
}

class LocalProfileRepository implements ProfileRepository {
  static const _key = 'profile';

  @override
  Future<Profile?> load() async {
    final raw = (await SharedPreferences.getInstance()).getString(_key);
    return raw == null ? null : Profile.tryFromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  @override
  Future<void> save(Profile profile) async =>
      (await SharedPreferences.getInstance()).setString(_key, jsonEncode(profile.toJson()));

  @override
  Future<void> clear() async => (await SharedPreferences.getInstance()).remove(_key);
}

class LocalJobsRepository implements JobsRepository {
  static const _key = 'assigned_jobs';

  @override
  Future<List<AssignedJob>> load() async {
    final raw = (await SharedPreferences.getInstance()).getString(_key);
    if (raw == null) return [];
    return [
      for (final j in jsonDecode(raw) as List<dynamic>) AssignedJob.fromJson(j as Map<String, dynamic>),
    ];
  }

  @override
  Future<void> save(List<AssignedJob> jobs) async => (await SharedPreferences.getInstance())
      .setString(_key, jsonEncode([for (final j in jobs) j.toJson()]));
}

class LocalControlRoomRepository implements ControlRoomRepository {
  static const _key = 'control_room';

  @override
  Future<Map<String, dynamic>?> load() async {
    final raw = (await SharedPreferences.getInstance()).getString(_key);
    return raw == null ? null : jsonDecode(raw) as Map<String, dynamic>;
  }

  @override
  Future<void> save(Map<String, dynamic> state) async =>
      (await SharedPreferences.getInstance()).setString(_key, jsonEncode(state));
}
