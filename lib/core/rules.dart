import 'package:flutter/services.dart' show rootBundle;

import 'format.dart';
import 'i18n.dart';

enum Role {
  technician('Site technician'),
  manager('Site manager');

  final String label;
  const Role(this.label);

  static Role parse(String value) => switch (value.trim().toLowerCase()) {
        'technician' || 'site technician' => Role.technician,
        'manager' || 'site manager' => Role.manager,
        _ => throw FormatException('unknown role "$value"'),
      };
}

enum Comparison {
  lt('<'),
  le('<='),
  gt('>'),
  ge('>=');

  final String symbol;
  const Comparison(this.symbol);

  static Comparison parse(String value) => Comparison.values.firstWhere(
        (c) => c.symbol == value.trim(),
        orElse: () => throw FormatException('unknown operator "$value"'),
      );
}

const Map<String, String> variableLabels = {
  'ws_10m': 'Wind speed',
  'r_100m': 'Relative humidity at 100 m',
  'ws_100m': 'Wind speed at 100 m',
  'wg_10m': 'Wind gusts',
  'wg_100m': 'Wind gusts at 100 m',
  'lpi': 'Lightning probability',
  'tp': 'Precipitation (10 min)',
  'tp_1h': 'Precipitation (1 h)',
  't_2m': 'Temperature',
  'r_50m': 'Relative humidity at 50 m',
  'rh_2m': 'Relative humidity',
  'd_2m': 'Dew point',
  'heat_index': 'Heat index',
  'vis': 'Visibility',
  'sf': 'Snowfall',
  'ia_bld1': 'Ice on blades',
};

/// One weather limit for a task, e.g. wind gusts < 12 m/s.
class LimitRule {
  final String variable;
  final Comparison op;
  final double threshold;
  final String unit;

  const LimitRule({
    required this.variable,
    required this.op,
    required this.threshold,
    this.unit = '',
  });

  String get label => t(variableLabels[variable] ?? variable);

  /// The value this limit checks in one forecast step, or null when missing.
  double? valueIn(Map<String, double> values) => values[variable];

  bool get isUpperLimit => op == Comparison.lt || op == Comparison.le;

  /// True when [value] keeps this limit. No margins: the organisers' rule.
  bool isSatisfied(double value) => switch (op) {
        Comparison.lt => value < threshold,
        Comparison.le => value <= threshold,
        Comparison.gt => value > threshold,
        Comparison.ge => value >= threshold,
      };

  /// Distance from [value] to the limit; positive while the limit holds.
  double margin(double value) =>
      isUpperLimit ? threshold - value : value - threshold;

  /// Margins smaller than 10 % of the threshold are shown as tight.
  double get tightBand => threshold.abs() * 0.1;

  String get unitSuffix => unit.isEmpty ? '' : ' $unit';

  String get limitText => '${op.symbol} ${formatNumber(threshold)}$unitSuffix';
}

/// A task with the continuous weather window it needs.
class TaskRule {
  final String id;

  /// English name from thresholds.csv. Stored in jobs and logs.
  final String name;

  /// The name in the app's language, for display.
  String get label => t(name);
  final Role role;

  /// Null when the task needs the whole working period (site access).
  final Duration? window;
  final List<LimitRule> limits;

  const TaskRule({
    required this.id,
    required String label,
    required this.role,
    required this.window,
    required this.limits,
  }) : name = label;

  bool get coversWorkingPeriod => window == null;

  String get windowLabel =>
      window == null ? 'whole working period' : formatDuration(window!);

  /// Forecast variables the limits read.
  Set<String> get variables => {for (final l in limits) l.variable};
}


class Site {
  final String id;
  final String label;
  final double lat;
  final double lon;

  /// First and last day (UTC) with forecast data, from `sites.csv`.
  /// Null when the file leaves them empty.
  final DateTime? firstDay;
  final DateTime? lastDay;

  /// Day the screens open on, for a repeatable demo. Optional.
  final DateTime? demoDay;

  /// Forecast-drift warning: look this far before and after the work for a
  /// broken limit (`warn_hours`, default 4 h)...
  final Duration warnAround;

  /// ...but only at forecast points at least this far ahead of now
  /// (`warn_after_hours`, default 6 h). Nearer forecasts are trusted.
  final Duration warnAfter;

  const Site({
    required this.id,
    required this.label,
    required this.lat,
    required this.lon,
    this.firstDay,
    this.lastDay,
    this.demoDay,
    this.warnAround = const Duration(hours: 4),
    this.warnAfter = const Duration(hours: 6),
  });

  /// Earliest day the date picker offers.
  DateTime get pickerFirst => firstDay ?? _today().subtract(const Duration(days: 365));

  /// Latest day the date picker offers.
  DateTime get pickerLast => lastDay ?? _today().add(const Duration(days: 365));

  /// Day the screens open on: the demo day, the first day with data, or today.
  DateTime get defaultDay => clampDay(demoDay ?? firstDay ?? _today());

  /// [day] moved inside this site's date range.
  DateTime clampDay(DateTime day) {
    if (day.isBefore(pickerFirst)) return pickerFirst;
    if (day.isAfter(pickerLast)) return pickerLast;
    return day;
  }

  /// Text for errors, e.g. "Wed 1 Jan to Wed 31 Dec 2025".
  String? get rangeLabel => firstDay == null || lastDay == null
      ? null
      : '${formatDay(firstDay!)} ${firstDay!.year} to ${formatDay(lastDay!)} ${lastDay!.year}';
}

DateTime _today() {
  final now = DateTime.now().toUtc();
  return DateTime.utc(now.year, now.month, now.day);
}

/// "4" or "2.5" hours; [fallback] when empty.
Duration _parseHours(String value, double fallback) =>
    Duration(minutes: ((value.isEmpty ? fallback : double.parse(value)) * 60).round());

DateTime? _parseDay(String value) {
  if (value.isEmpty) return null;
  final d = DateTime.parse(value);
  return DateTime.utc(d.year, d.month, d.day);
}

class RuleSet {
  final Map<String, TaskRule> tasks;
  final Map<String, Site> sites;

  /// `#` comment lines from the thresholds file, shown in the app.
  final List<String> notes;

  /// Short hash of the thresholds file, written to every log entry.
  final String fingerprint;

  const RuleSet({
    required this.tasks,
    required this.sites,
    required this.notes,
    required this.fingerprint,
  });

  Set<String> get variables => {for (final t in tasks.values) ...t.variables};

  /// The same rules with one more line on the info card.
  RuleSet withNote(String note) => RuleSet(
        tasks: tasks,
        sites: sites,
        notes: [...notes, note],
        fingerprint: fingerprint,
      );
}

typedef _CsvLine = ({int number, List<String> cells});

List<_CsvLine> _csvLines(String csv, List<String> notes) {
  final lines = <_CsvLine>[];
  final raw = csv.split(RegExp(r'\r?\n'));
  for (var i = 0; i < raw.length; i++) {
    final line = raw[i].trim();
    if (line.isEmpty) continue;
    if (line.startsWith('#')) {
      notes.add(line.substring(1).trim());
      continue;
    }
    lines.add((number: i + 1, cells: [for (final c in line.split(',')) c.trim()]));
  }
  return lines;
}

int Function(String) _columnFinder(List<String> header, String file) =>
    (name) {
      final index = header.indexOf(name);
      if (index < 0) throw FormatException('$file is missing column "$name"');
      return index;
    };

Duration? _parseWindow(String value) {
  if (value.toLowerCase() == 'period') return null;
  final hours = double.parse(value);
  if (hours <= 0) throw FormatException('window_hours must be above 0');
  return Duration(minutes: (hours * 60).round());
}

/// Parses rows of `task_id,role,task,window_hours,variable,operator,threshold,unit`.
///
/// One row per limit. `window_hours` is a number of hours or `period`.
/// Cells must not contain commas.
({Map<String, TaskRule> tasks, List<String> notes}) parseThresholdsCsv(
  String csv,
) {
  final notes = <String>[];
  final lines = _csvLines(csv, notes);
  if (lines.isEmpty) throw const FormatException('thresholds CSV is empty');
  final col = _columnFinder(lines.first.cells, 'thresholds CSV');
  final cTask = col('task_id'), cRole = col('role'), cLabel = col('task');
  final cWindow = col('window_hours'), cVar = col('variable');
  final cOp = col('operator'), cThreshold = col('threshold'), cUnit = col('unit');

  final order = <String>[];
  final meta = <String, (String, Role, Duration?)>{};
  final limits = <String, List<LimitRule>>{};
  for (final line in lines.skip(1)) {
    String cell(int i) => i < line.cells.length ? line.cells[i] : '';
    try {
      final id = cell(cTask);
      if (id.isEmpty) throw const FormatException('task_id is empty');
      final rule = LimitRule(
        variable: cell(cVar),
        op: Comparison.parse(cell(cOp)),
        threshold: double.parse(cell(cThreshold)),
        unit: cell(cUnit),
      );
      if (!meta.containsKey(id)) {
        order.add(id);
        meta[id] = (cell(cLabel), Role.parse(cell(cRole)), _parseWindow(cell(cWindow)));
        limits[id] = [];
      }
      limits[id]!.add(rule);
    } on FormatException catch (e) {
      throw FormatException('thresholds CSV line ${line.number}: ${e.message}');
    }
  }

  return (
    tasks: {
      for (final id in order)
        id: TaskRule(
          id: id,
          label: meta[id]!.$1,
          role: meta[id]!.$2,
          window: meta[id]!.$3,
          limits: limits[id]!,
        ),
    },
    notes: notes,
  );
}

/// Parses rows of `id,label,lat,lon[,first_day,last_day,demo_day,warn_hours,warn_after_hours]`.
///
/// `first_day` and `last_day` (YYYY-MM-DD, UTC) are optional and limit the
/// date pickers to the days the forecast data covers.
Map<String, Site> parseSitesCsv(String csv) {
  final lines = _csvLines(csv, []);
  if (lines.isEmpty) throw const FormatException('sites CSV is empty');
  final header = lines.first.cells;
  final col = _columnFinder(header, 'sites CSV');
  final cId = col('id'), cLabel = col('label'), cLat = col('lat'), cLon = col('lon');
  final cFirst = header.indexOf('first_day'), cLast = header.indexOf('last_day');
  final cDemo = header.indexOf('demo_day');
  final cWarn = header.indexOf('warn_hours'), cWarnAfter = header.indexOf('warn_after_hours');
  final sites = <String, Site>{};
  for (final line in lines.skip(1)) {
    String optional(int i) => i >= 0 && i < line.cells.length ? line.cells[i] : '';
    try {
      final site = Site(
        id: line.cells[cId],
        label: line.cells[cLabel],
        lat: double.parse(line.cells[cLat]),
        lon: double.parse(line.cells[cLon]),
        firstDay: _parseDay(optional(cFirst)),
        lastDay: _parseDay(optional(cLast)),
        demoDay: _parseDay(optional(cDemo)),
        warnAround: _parseHours(optional(cWarn), 4),
        warnAfter: _parseHours(optional(cWarnAfter), 6),
      );
      if (site.firstDay != null &&
          site.lastDay != null &&
          site.lastDay!.isBefore(site.firstDay!)) {
        throw const FormatException('last_day is before first_day');
      }
      sites[site.id] = site;
    } on Object catch (e) {
      throw FormatException('sites CSV line ${line.number}: $e');
    }
  }
  return sites;
}

String _fingerprint(String text) {
  var hash = 0x811c9dc5;
  for (final unit in text.codeUnits) {
    hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

/// Builds the rules from the CSV texts, from the server or the app.
/// Only the organisers' thresholds decide; there are no extra checks.
RuleSet buildRuleSet({
  required String thresholdsCsv,
  required String sitesCsv,
}) {
  final parsed = parseThresholdsCsv(thresholdsCsv);
  final sites = parseSitesCsv(sitesCsv);
  if (parsed.tasks.isEmpty) throw const FormatException('no tasks in thresholds CSV');
  if (sites.isEmpty) throw const FormatException('no sites in sites CSV');
  return RuleSet(
    tasks: parsed.tasks,
    sites: sites,
    notes: parsed.notes,
    fingerprint: _fingerprint(thresholdsCsv),
  );
}

/// Builds the rules from the CSV files built into the app.
Future<RuleSet> loadRuleSet() async => buildRuleSet(
      thresholdsCsv: await rootBundle.loadString('assets/thresholds.csv'),
      sitesCsv: await rootBundle.loadString('assets/sites.csv'),
    );
