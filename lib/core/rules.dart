import 'dart:math' as math;

import 'package:flutter/services.dart' show rootBundle;

import 'format.dart';
import '../l10n/tr.dart';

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
  'ws_100m': 'Wind speed',
  'wg_10m': 'Wind gusts',
  'wg_100m': 'Wind gusts',
  'lpi': 'Lightning probability',
  'tp': 'Precipitation (10 min)',
  'tp_1h': 'Precipitation per hour',
  't_2m': 'Temperature',
  'r_50m': 'Relative humidity at 50 m',
  'r_100m': 'Relative humidity',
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

  /// For a computed limit: the forecast variable it is worked out from,
  /// multiplied by [scale]. Example: the gust at hook height is
  /// `ws_100m` × 1.20 at 50 m.
  final String? scaleFrom;
  final double scale;

  /// Name shown instead of the variable's label.
  final String? labelOverride;

  /// True for WeDriGo's own safety checks, which can only make a verdict
  /// stricter than the organisers' thresholds.
  final bool extra;

  const LimitRule({
    required this.variable,
    required this.op,
    required this.threshold,
    this.unit = '',
    this.scaleFrom,
    this.scale = 1,
    this.labelOverride,
    this.extra = false,
  });

  /// The limit's name in the current language.
  String get label {
    final override = labelOverride;
    if (override != null) {
      final hook = RegExp(r'^Gust at (.+) m hook height$').firstMatch(override);
      return hook == null ? tr(override) : trf('Gust at {0} m hook height', [hook.group(1)]);
    }
    // Tasks have an upper and a lower temperature limit; name them apart.
    if (variable == 't_2m') return tr(isUpperLimit ? 'Max temperature' : 'Min temperature');
    return tr(variableLabels[variable] ?? variable);
  }

  /// The forecast variable this limit reads.
  String get sourceVariable => scaleFrom ?? variable;

  /// The value this limit checks in one forecast step, or null when missing.
  double? valueIn(Map<String, double> values) {
    final source = scaleFrom;
    if (source == null) return values[variable];
    final v = values[source];
    return v == null ? null : double.parse((v * scale).toStringAsFixed(2));
  }

  bool get isUpperLimit => op == Comparison.lt || op == Comparison.le;

  /// Wind limits get stricter margins further ahead (see [effectiveThreshold]).
  bool get isWindLimit =>
      variable.startsWith('ws_') || variable.startsWith('wg_') || variable == hookGustVariable;

  /// [threshold] scaled by [alpha] for wind upper limits; others unchanged.
  ///
  /// Inspired by the DNV-ST-N001 alpha factor: the further ahead a forecast,
  /// the more margin it needs. Values are set per site, not a standard.
  double effectiveThreshold(double alpha) =>
      alpha < 1 && isUpperLimit && isWindLimit && threshold > 0 ? threshold * alpha : threshold;

  bool isSatisfied(double value, {double alpha = 1}) {
    final t = effectiveThreshold(alpha);
    return switch (op) {
      Comparison.lt => value < t,
      Comparison.le => value <= t,
      Comparison.gt => value > t,
      Comparison.ge => value >= t,
    };
  }

  /// Distance from [value] to the limit; positive while the limit holds.
  double margin(double value) =>
      isUpperLimit ? threshold - value : value - threshold;

  /// Margins smaller than 10 % of the threshold are shown as tight.
  double get tightBand => threshold.abs() * 0.1;

  String get unitSuffix => unit.isEmpty ? '' : ' $unit';

  /// [unitSuffix] for the screen: a non-breaking space before the unit and a
  /// word joiner after "/", so "12 m/s" and "0 kg/m²" never wrap.
  String get unitShown => unit.isEmpty ? '' : '\u00A0${unit.replaceAll('/', '/\u2060')}';

  String get limitText => '${op.symbol} ${formatNumber(threshold)}$unitSuffix';

  /// [limitText] with ≤ and ≥ instead of the CSV's <= and >=, for people.
  String get limitShown {
    final sign = switch (op) {
      Comparison.lt => '<',
      Comparison.le => '≤',
      Comparison.gt => '>',
      Comparison.ge => '≥',
    };
    return '$sign\u00A0${formatNumber(threshold)}$unitShown';
  }
}

/// Variable name of the computed 3-second gust at hook height.
const String hookGustVariable = 'gust_hook';

/// Gust factor from the 10 m mean wind to the 3-second gust at height [z]
/// metres: (z/10)^0.14 + 0.4 (EN 13000 / FEM 5.016).
double hookGustFactor(double z) => math.pow(z / 10, 0.14) + 0.4;

/// The forecast wind the hook-height gust is worked out from. The official
/// limits use the 100 m wind (`ws_100m`), so there is no 10 m wind.
const String hookGustSource = 'ws_100m';

/// [hookGustFactor], but from the 100 m mean wind: the 10 m wind is the
/// 100 m wind divided by (100/10)^0.14, the same power-law profile.
double hookGustFactorFrom100m(double z) => hookGustFactor(z) / math.pow(10, 0.14);

/// WeDriGo's extra safety settings for a task, from `assets/task_settings.csv`.
class TaskSettings {
  /// Highest point of the boom or hook in metres, for lifting tasks.
  final double? liftHeightM;

  /// Crane chart limit for the 3-second gust at that height, in m/s.
  final double? chartGustLimit;

  /// Longest continuous rope suspension allowed, for rope-access tasks.
  final Duration? maxSuspension;

  /// Time to get down or to safety after this task. Sets when the
  /// climb-down alarm rings; never changes a decision.
  final Duration? getDown;

  const TaskSettings({this.liftHeightM, this.chartGustLimit, this.maxSuspension, this.getDown});

  static const none = TaskSettings();
}

/// A task with the continuous weather window it needs.
class TaskRule {
  final String id;

  /// The English name from the CSV; [label] is it in the current language.
  final String labelEn;
  String get label => tr(labelEn);
  final Role role;

  /// Null when the task needs the whole working period (site access).
  final Duration? window;
  final List<LimitRule> limits;
  final TaskSettings settings;

  const TaskRule({
    required this.id,
    required String label,
    required this.role,
    required this.window,
    required this.limits,
    this.settings = TaskSettings.none,
  }) : labelEn = label;

  bool get coversWorkingPeriod => window == null;

  String get windowLabel =>
      window == null ? tr('whole working period') : formatDuration(window!);

  /// Forecast variables the limits read.
  Set<String> get variables => {for (final l in limits) l.sourceVariable};

  /// True when WeDriGo adds checks to the organisers' limits.
  /// Time to get down after this task (task_settings.csv), 20 min if unset.
  Duration get getDown => settings.getDown ?? const Duration(minutes: 20);

  bool get hasExtraChecks => limits.any((l) => l.extra);

  /// The task with the organisers' limits only.
  TaskRule get organiserRule => hasExtraChecks
      ? TaskRule(
          id: id,
          label: labelEn,
          role: role,
          window: window,
          limits: [for (final l in limits) if (!l.extra) l],
          settings: settings,
        )
      : this;

  /// The task with [settings] applied: a lifting task also checks the gust
  /// at hook height against the crane chart limit.
  TaskRule withSettings(TaskSettings s) {
    final height = s.liftHeightM;
    final chart = s.chartGustLimit;
    final base = [for (final l in limits) if (!l.extra) l];
    return TaskRule(
      id: id,
      label: labelEn,
      role: role,
      window: window,
      settings: s,
      limits: [
        ...base,
        if (height != null && chart != null)
          LimitRule(
            variable: hookGustVariable,
            op: Comparison.lt,
            threshold: chart,
            unit: 'm/s',
            scaleFrom: hookGustSource,
            scale: double.parse(hookGustFactorFrom100m(height).toStringAsFixed(3)),
            labelOverride: 'Gust at ${formatNumber(height)} m hook height',
            extra: true,
          ),
      ],
    );
  }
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

  const Site({
    required this.id,
    required this.label,
    required this.lat,
    required this.lon,
    this.firstDay,
    this.lastDay,
    this.demoDay,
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

/// Parses rows of `id,label,lat,lon[,first_day,last_day,demo_day]`.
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

/// Parses rows of `task_id,lift_height_m,chart_gust_limit_ms,max_suspension_hours`.
/// Empty cells mean the setting does not apply.
Map<String, TaskSettings> parseTaskSettingsCsv(String csv) {
  final lines = _csvLines(csv, []);
  if (lines.isEmpty) return const {};
  final header = lines.first.cells;
  final col = _columnFinder(header, 'task settings CSV');
  final cTask = col('task_id');
  final cHeight = header.indexOf('lift_height_m');
  final cChart = header.indexOf('chart_gust_limit_ms');
  final cSuspension = header.indexOf('max_suspension_hours');
  final cGetDown = header.indexOf('get_down_minutes');
  double? number(List<String> cells, int i) =>
      i < 0 || i >= cells.length || cells[i].isEmpty ? null : double.parse(cells[i]);
  final out = <String, TaskSettings>{};
  for (final line in lines.skip(1)) {
    try {
      final hours = number(line.cells, cSuspension);
      final getDown = number(line.cells, cGetDown);
      out[line.cells[cTask]] = TaskSettings(
        liftHeightM: number(line.cells, cHeight),
        chartGustLimit: number(line.cells, cChart),
        maxSuspension: hours == null ? null : Duration(minutes: (hours * 60).round()),
        getDown: getDown == null ? null : Duration(minutes: getDown.round()),
      );
    } on Object catch (e) {
      throw FormatException('task settings CSV line ${line.number}: $e');
    }
  }
  return out;
}

String _fingerprint(String text) {
  var hash = 0x811c9dc5;
  for (final unit in text.codeUnits) {
    hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

/// Builds the rules from the three CSV texts, from the server or the app.
RuleSet buildRuleSet({
  required String thresholdsCsv,
  required String sitesCsv,
  required String settingsCsv,
}) {
  final parsed = parseThresholdsCsv(thresholdsCsv);
  final sites = parseSitesCsv(sitesCsv);
  final settings = parseTaskSettingsCsv(settingsCsv);
  if (parsed.tasks.isEmpty) throw const FormatException('no tasks in thresholds CSV');
  if (sites.isEmpty) throw const FormatException('no sites in sites CSV');
  return RuleSet(
    tasks: {
      for (final e in parsed.tasks.entries)
        e.key: settings[e.key] == null ? e.value : e.value.withSettings(settings[e.key]!),
    },
    sites: sites,
    notes: parsed.notes,
    fingerprint: _fingerprint(thresholdsCsv + settingsCsv),
  );
}

/// Builds the rules from the CSV files built into the app.
Future<RuleSet> loadRuleSet() async => buildRuleSet(
      thresholdsCsv: await rootBundle.loadString('assets/thresholds.csv'),
      sitesCsv: await rootBundle.loadString('assets/sites.csv'),
      settingsCsv: await rootBundle.loadString('assets/task_settings.csv'),
    );
