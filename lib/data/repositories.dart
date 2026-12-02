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
