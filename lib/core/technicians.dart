/// A technician the manager's week planner can give jobs to.
class Technician {
  final String name;

  /// Task ids this technician may do; null means all tasks.
  final Set<String>? skills;

  const Technician(this.name, [this.skills]);

  bool canDo(String taskId) => skills == null || skills!.contains(taskId);
}
