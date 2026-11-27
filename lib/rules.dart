/// A single weather threshold rule for a task.
class LimitRule {
  final String variable;
  final bool isMax; // true: value < threshold, false: value > threshold
  final double threshold;
  final String unit;

  const LimitRule({
    required this.variable,
    required this.isMax,
    required this.threshold,
    this.unit = '',
  });

  bool isSatisfied(double value) =>
      isMax ? value < threshold : value > threshold;

  String describeFailure(double value) {
    final op = isMax ? '>=' : '<=';
    final u = unit.isEmpty ? '' : ' $unit';
    return '$variable ${value.toStringAsFixed(1)}$u ($op ${threshold.toStringAsFixed(0)}$u)';
  }
}

/// Task definition with required consecutive hours and weather limits.
class TaskRule {
  final String id;
  final String label;
  final int requiredHours;
  final List<LimitRule> limits;
  final bool isAssumption;

  const TaskRule({
    required this.id,
    required this.label,
    required this.requiredHours,
    required this.limits,
    this.isAssumption = false,
  });
}

/// Site coordinates.
class Site {
  final String id;
  final String label;
  final double lat;
  final double lon;

  const Site({
    required this.id,
    required this.label,
    required this.lat,
    required this.lon,
  });
}

const Map<String, Site> sites = {
  'osnabrueck': Site(
    id: 'osnabrueck',
    label: 'Osnabrück',
    lat: 52.27,
    lon: 8.444,
  ),
};

const Map<String, TaskRule> taskRules = {
  'blade_delamination_repair': TaskRule(
    id: 'blade_delamination_repair',
    label: 'Blade Delamination Repair (3h)',
    requiredHours: 3,
    limits: [
      LimitRule(variable: 'ws_100m', isMax: true, threshold: 10, unit: 'm/s'),
      LimitRule(variable: 'wg_100m', isMax: true, threshold: 12, unit: 'm/s'),
      LimitRule(variable: 'lpi', isMax: true, threshold: 5),
      LimitRule(variable: 'tp', isMax: true, threshold: 1, unit: 'mm'),
      LimitRule(variable: 't_2m', isMax: false, threshold: -5, unit: '°C'),
      LimitRule(variable: 'r_50m', isMax: true, threshold: 95, unit: '%'),
    ],
  ),
  // Placeholder limits marked as assumption.
  'crane_operation': TaskRule(
    id: 'crane_operation',
    label: 'Crane Operation (4h) [assumption]',
    requiredHours: 4,
    isAssumption: true,
    limits: [
      LimitRule(variable: 'ws_100m', isMax: true, threshold: 9, unit: 'm/s'),
      LimitRule(variable: 'wg_100m', isMax: true, threshold: 11, unit: 'm/s'),
      LimitRule(variable: 'lpi', isMax: true, threshold: 2),
      LimitRule(variable: 'tp', isMax: true, threshold: 2, unit: 'mm'),
    ],
  ),
  // Placeholder limits marked as assumption.
  'tower_inspection': TaskRule(
    id: 'tower_inspection',
    label: 'Tower Inspection (2h) [assumption]',
    requiredHours: 2,
    isAssumption: true,
    limits: [
      LimitRule(variable: 'ws_100m', isMax: true, threshold: 14, unit: 'm/s'),
      LimitRule(variable: 'wg_100m', isMax: true, threshold: 18, unit: 'm/s'),
      LimitRule(variable: 'lpi', isMax: true, threshold: 5),
      LimitRule(variable: 'tp', isMax: true, threshold: 3, unit: 'mm'),
    ],
  ),
};
