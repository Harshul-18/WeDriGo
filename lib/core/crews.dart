/// A crew the manager can plan, from `assets/crews.csv`.
class Crew {
  final String name; // "Crew 1"
  final String lead;

  /// Task ids this crew may do; null means all tasks.
  final Set<String>? skills;

  const Crew(this.name, this.lead, this.skills);

  bool canDo(String taskId) => skills == null || skills!.contains(taskId);
}

/// Parses `crew,lead,skills`. `skills` is `all` or task ids joined by `;`.
List<Crew> parseCrewsCsv(String csv) {
  final rows = [
    for (final line in csv.split(RegExp(r'\r?\n')))
      if (line.trim().isNotEmpty && !line.trim().startsWith('#')) line.split(',').map((c) => c.trim()).toList(),
  ];
  if (rows.isEmpty) return const [];
  final header = rows.first;
  final cCrew = header.indexOf('crew'), cLead = header.indexOf('lead'), cSkills = header.indexOf('skills');
  if (cCrew < 0) throw const FormatException('crews CSV is missing column "crew"');
  return [
    for (final r in rows.skip(1))
      Crew(
        r[cCrew],
        cLead >= 0 && cLead < r.length ? r[cLead] : '',
        () {
          final s = cSkills >= 0 && cSkills < r.length ? r[cSkills] : 'all';
          return s.isEmpty || s.toLowerCase() == 'all' ? null : s.split(';').map((x) => x.trim()).toSet();
        }(),
      ),
  ];
}
