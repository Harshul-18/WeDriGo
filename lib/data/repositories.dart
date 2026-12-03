// Storage for jobs, check-ins and alerts.
//
// In this prototype everything is stored on the phone and both roles run on
// one phone. Each store is behind a small interface so a real backend (a
// Worker with a database, push via FCM, SMS via Twilio) can replace the local
// version later without touching the screens.

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// The crews a manager can assign work to.
const List<String> crewNames = ['Crew 1', 'Crew 2', 'Crew 3'];

/// The user of this phone.
class Profile {
  final String name;
  final String crew;
  final String phone;
  final String supervisorPhone;

  /// Names the user typed in: their site manager, and the lead of each crew.
  final String managerName;
  final Map<String, String> crewLeads;

  /// Time to get down. Sets the climb-down alarm; never changes a decision.
  final int descentMinutes;

  const Profile({
    required this.name,
    required this.crew,
    required this.phone,
    required this.supervisorPhone,
    required this.descentMinutes,
    this.managerName = 'Anna Becker',
    this.crewLeads = const {'Crew 1': 'Jonas Weber', 'Crew 2': 'Alex', 'Crew 3': 'Lena Fischer'},
  });

  /// Demo values, shown on the first-launch screen.
  static const demo = Profile(
    name: 'Alex',
    crew: 'Crew 2',
    phone: '+49 151 0000 0002',
    supervisorPhone: '+49 151 0000 0099',
    descentMinutes: 20,
  );

  Duration get descent => Duration(minutes: descentMinutes);

  Map<String, dynamic> toJson() => {
        'name': name,
        'crew': crew,
        'phone': phone,
        'supervisorPhone': supervisorPhone,
        'descentMinutes': descentMinutes,
        'managerName': managerName,
        'crewLeads': crewLeads,
      };

  factory Profile.fromJson(Map<String, dynamic> j) => Profile(
        name: j['name'] as String,
        crew: j['crew'] as String,
        phone: j['phone'] as String,
        supervisorPhone: j['supervisorPhone'] as String,
        descentMinutes: j['descentMinutes'] as int,
        // Profiles saved before names existed get the demo names.
        managerName: j['managerName'] as String? ?? Profile.demo.managerName,
        crewLeads: (j['crewLeads'] as Map?)?.cast<String, String>() ?? Profile.demo.crewLeads,
      );
}

enum AssignedStatus { isNew, planned, done }

/// A job a site manager gave to a crew.
class AssignedJob {
  final String id;
  final String crew;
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
    required this.crew,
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
        'crew': crew,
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
        crew: j['crew'] as String,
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
    return raw == null ? null : Profile.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  @override
  Future<void> save(Profile profile) async =>
      (await SharedPreferences.getInstance()).setString(_key, jsonEncode(profile.toJson()));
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
