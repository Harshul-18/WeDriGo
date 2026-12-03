import 'config.dart';
import 'rules.dart';

/// One of the organisers' 12 test scenarios, from `assets/scenarios.csv`.
class Scenario {
  final String id; // "s4a"
  final int number; // 1 to 6
  final String taskId;
  final String siteId;
  final int attempt; // 1 or 2
  final DateTime dateIni; // first day assessed (UTC)
  final DateTime dateEnd; // end of the period, see [dateEndExclusive]

  const Scenario({
    required this.id,
    required this.number,
    required this.taskId,
    required this.siteId,
    required this.attempt,
    required this.dateIni,
    required this.dateEnd,
  });

  /// Tasks 1-3 are the manager's, 4-6 the technician's.
  Role get role => number <= 3 ? Role.manager : Role.technician;

  /// Days assessed: date_ini up to date_end (date_end itself only when it is
  /// inclusive). The technician always assesses one day.
  int get days {
    if (role == Role.technician) return 1;
    final n = dateEnd.difference(dateIni).inDays + (dateEndExclusive ? 0 : 1);
    return n.clamp(1, lookAheadOptions.last);
  }
}

/// Parses `id,number,task_id,site_id,attempt,date_ini,date_end`.
List<Scenario> parseScenariosCsv(String csv) {
  final rows = [
    for (final line in csv.split(RegExp(r'\r?\n')))
      if (line.trim().isNotEmpty && !line.trim().startsWith('#')) line.split(',').map((c) => c.trim()).toList(),
  ];
  if (rows.isEmpty) return const [];
  final header = rows.first;
  int col(String name) {
    final i = header.indexOf(name);
    if (i < 0) throw FormatException('scenarios CSV is missing column "$name"');
    return i;
  }

  DateTime day(String value) {
    final d = DateTime.parse(value);
    return DateTime.utc(d.year, d.month, d.day);
  }

  final cId = col('id'), cNumber = col('number'), cTask = col('task_id'), cSite = col('site_id');
  final cAttempt = col('attempt'), cIni = col('date_ini'), cEnd = col('date_end');
  return [
    for (final r in rows.skip(1))
      Scenario(
        id: r[cId],
        number: int.parse(r[cNumber]),
        taskId: r[cTask],
        siteId: r[cSite],
        attempt: int.parse(r[cAttempt]),
        dateIni: day(r[cIni]),
        dateEnd: day(r[cEnd]),
      ),
  ];
}
