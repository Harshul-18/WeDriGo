import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'rules.dart';

const String _weatherHost =
    'https://fnsbxsrvsdsdojwe01-g3d8a4ajdmg4dtaw.westeurope-01.azurewebsites.net';
const String _weatherPath = '/api/timeseries/simulation/json';

/// The organisers' forecast API, used when the server gives no other one.
const String defaultWeatherEndpoint = '$_weatherHost$_weatherPath';

/// Where [fetchForecast] posts.
///
/// The organisers' API sends no CORS headers, so a browser cannot call it
/// directly. On web, the default endpoint is the page's own `/api/` path,
/// which the dev server forwards to [_weatherHost] (see web_dev_config.yaml).
/// Phone and desktop builds, and any server-configured endpoint, are used as given.
Uri weatherUri() {
  if (kIsWeb && weatherEndpoint == defaultWeatherEndpoint) {
    return Uri.base.resolve(_weatherPath);
  }
  return Uri.parse(weatherEndpoint);
}

/// The forecast API in use. Set once at start-up from the server settings.
String weatherEndpoint = defaultWeatherEndpoint;

/// Demo switch: when true, the phone acts as if it has no data signal and
/// every check uses a saved or bundled forecast.
bool phoneDataOff = false;

/// The organisers' weather API is on (hackathon day, 3 Dec 2026). Turn it
/// off with `--dart-define=WEDRIGO_USE_API=false` to use only saved and
/// bundled copies.
const bool useWeatherApi = bool.fromEnvironment('WEDRIGO_USE_API', defaultValue: true);

/// Thrown instead of a network call while [phoneDataOff] is on.
class NoDataSignal implements Exception {
  const NoDataSignal();

  @override
  String toString() => 'No data signal';
}

/// Variables computed on the phone, mapped to the API variables they need.
///
/// - `tp_1h` sums the last six 10-minute `tp` steps, for limits in mm per hour
///   (our reading of the organisers' "mm/h"; see open question 2 in config.dart).
/// - `rh_2m` is relative humidity at 2 m from temperature and dew point.
/// - `heat_index` is the NOAA heat index (°C) from `t_2m` and `rh_2m`.
///
/// The sandbox API has no heat-index series, so it is derived here. If the
/// organizers provide one, use its API name in the thresholds file instead.
const Map<String, List<String>> derivedSources = {
  'tp_1h': ['tp'],
  'rh_2m': ['t_2m', 'd_2m'],
  'heat_index': ['t_2m', 'd_2m'],
};

/// API variables needed to provide [variables], derived ones expanded.
Set<String> apiVariablesFor(Set<String> variables) => {
      for (final v in variables) ...derivedSources[v] ?? [v],
    };

/// One 10-minute forecast step.
class WeatherRow {
  final DateTime time;
  final Map<String, double> values;

  const WeatherRow({required this.time, required this.values});
}

/// The API answered but has no series for this place or period.
class NoForecastData implements Exception {
  final String message;
  const NoForecastData(this.message);

  @override
  String toString() => message;
}

class ForecastSnapshot {
  final String siteId;
  final DateTime from;
  final DateTime to;
  final DateTime fetchedAt;
  final List<WeatherRow> rows;
  final bool fromCache;

  /// True for the forecast copy shipped with the app for offline demos.
  final bool bundled;

  /// True for made-up weather (the fake test site). Never a real forecast.
  final bool synthetic;

  const ForecastSnapshot({
    required this.siteId,
    required this.from,
    required this.to,
    required this.fetchedAt,
    required this.rows,
    this.fromCache = false,
    this.bundled = false,
    this.synthetic = false,
  });

  /// "Live", "Offline copy" or the bundled organisers' copy.
  String get sourceLabel =>
      bundled ? "Bundled copy of the organisers' forecast" : (fromCache ? 'Offline copy' : 'Live');

  Set<String> get variables => rows.isEmpty ? {} : rows.first.values.keys.toSet();

  bool covers(String site, DateTime start, DateTime end, Set<String> needed) =>
      siteId == site &&
      !from.isAfter(start) &&
      !to.isBefore(end) &&
      variables.containsAll(needed);

  ForecastSnapshot slice(DateTime start, DateTime end) => ForecastSnapshot(
        siteId: siteId,
        from: start,
        to: end,
        fetchedAt: fetchedAt,
        rows: [
          for (final r in rows)
            if (!r.time.isBefore(start) && !r.time.isAfter(end)) r,
        ],
        fromCache: fromCache,
        bundled: bundled,
        synthetic: synthetic,
      );

  Map<String, dynamic> toJson() => {
        'siteId': siteId,
        'from': from.toIso8601String(),
        'to': to.toIso8601String(),
        'fetchedAt': fetchedAt.toIso8601String(),
        if (synthetic) 'synthetic': true,
        'rows': [
          for (final r in rows) {'t': r.time.millisecondsSinceEpoch, 'v': r.values},
        ],
      };

  factory ForecastSnapshot.fromJson(Map<String, dynamic> json) => ForecastSnapshot(
        siteId: json['siteId'] as String,
        from: DateTime.parse(json['from'] as String).toUtc(),
        to: DateTime.parse(json['to'] as String).toUtc(),
        fetchedAt: DateTime.parse(json['fetchedAt'] as String).toUtc(),
        rows: [
          for (final raw in json['rows'] as List<dynamic>)
            WeatherRow(
              time: DateTime.fromMillisecondsSinceEpoch(
                (raw as Map<String, dynamic>)['t'] as int,
                isUtc: true,
              ),
              values: {
                for (final e in (raw['v'] as Map<String, dynamic>).entries)
                  e.key: (e.value as num).toDouble(),
              },
            ),
        ],
        fromCache: true,
        synthetic: json['synthetic'] == true,
      );
}

/// Parses the API JSON body into chronologically sorted [WeatherRow]s.
List<WeatherRow> parseWeatherResponse(String body) {
  final decoded = jsonDecode(body) as Map<String, dynamic>;
  final data = decoded['data'] as List<dynamic>?;
  if (data == null || data.isEmpty) return [];

  final firstSite = data.first as Map<String, dynamic>;
  final variables = firstSite['variables'] as List<dynamic>? ?? const [];
  final byTime = <DateTime, Map<String, double>>{};

  for (final rawVar in variables) {
    final varMap = rawVar as Map<String, dynamic>;
    final name = varMap['name'] as String?;
    final series = varMap['series'] as List<dynamic>?;
    if (name == null || series == null) continue;

    for (final rawPoint in series) {
      final point = rawPoint as Map<String, dynamic>;
      final dateStr = point['date'] as String?;
      final numVal = point['value'] as num?;
      if (dateStr == null || numVal == null) continue;
      byTime.putIfAbsent(DateTime.parse(dateStr).toUtc(), () => {})[name] =
          numVal.toDouble();
    }
  }

  final times = byTime.keys.toList()..sort();
  return [for (final t in times) WeatherRow(time: t, values: byTime[t]!)];
}

/// Adds the [derivedSources] variables listed in [wanted] to every row.
List<WeatherRow> withDerivedVariables(List<WeatherRow> rows, Set<String> wanted) {
  if (!wanted.any(derivedSources.containsKey)) return rows;
  return [
    for (var i = 0; i < rows.length; i++)
      WeatherRow(time: rows[i].time, values: _derive(rows, i, wanted)),
  ];
}

Map<String, double> _derive(List<WeatherRow> rows, int i, Set<String> wanted) {
  final values = {...rows[i].values};
  if (wanted.contains('tp_1h') && values.containsKey('tp')) {
    values['tp_1h'] = _hourSum(rows, i, 'tp');
  }
  final t = values['t_2m'], dew = values['d_2m'];
  if (t != null && dew != null) {
    final rh = relativeHumidity(t, dew);
    if (wanted.contains('rh_2m')) values['rh_2m'] = _round(rh, 1);
    if (wanted.contains('heat_index')) values['heat_index'] = _round(heatIndex(t, rh), 1);
  }
  return values;
}

double _round(double value, int digits) => double.parse(value.toStringAsFixed(digits));

/// Relative humidity (%) from air temperature and dew point in °C (Magnus).
double relativeHumidity(double tempC, double dewPointC) {
  double vapour(double c) => math.exp(17.625 * c / (243.04 + c));
  return (100 * vapour(dewPointC) / vapour(tempC)).clamp(0, 100).toDouble();
}

/// NOAA heat index in °C. Below about 27 °C it stays close to the air temperature.
double heatIndex(double tempC, double humidity) {
  final t = tempC * 9 / 5 + 32;
  final rh = humidity;
  var hi = 0.5 * (t + 61 + (t - 68) * 1.2 + rh * 0.094);
  if ((hi + t) / 2 >= 80) {
    hi = -42.379 +
        2.04901523 * t +
        10.14333127 * rh -
        0.22475541 * t * rh -
        0.00683783 * t * t -
        0.05481717 * rh * rh +
        0.00122874 * t * t * rh +
        0.00085282 * t * rh * rh -
        0.00000199 * t * t * rh * rh;
    if (rh < 13 && t >= 80 && t <= 112) {
      hi -= (13 - rh) / 4 * math.sqrt((17 - (t - 95).abs()) / 17);
    } else if (rh > 85 && t >= 80 && t <= 87) {
      hi += (rh - 85) / 10 * (87 - t) / 5;
    }
  }
  return (hi - 32) * 5 / 9;
}

double _hourSum(List<WeatherRow> rows, int index, String variable) {
  final end = rows[index].time;
  var sum = 0.0;
  for (var j = index; j >= 0; j--) {
    if (end.difference(rows[j].time) >= const Duration(hours: 1)) break;
    sum += rows[j].values[variable] ?? 0;
  }
  return double.parse(sum.toStringAsFixed(3));
}

/// Fetches 10-minute steps for [site] from [from] to [to], both inclusive.
Future<ForecastSnapshot> fetchForecast({
  required Site site,
  required DateTime from,
  required DateTime to,
  required Set<String> variables,
  http.Client? client,
}) async {
  if (phoneDataOff) throw const NoDataSignal();
  final apiVariables = apiVariablesFor(variables).toList()..sort();
  // One extra hour so hourly sums are complete at the first step.
  final requestFrom = from.subtract(const Duration(hours: 1));
  final httpClient = client ?? http.Client();
  try {
    final response = await httpClient
        .post(
          weatherUri(),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'from': requestFrom.toUtc().millisecondsSinceEpoch,
            'to': to.toUtc().millisecondsSinceEpoch,
            'coordinates': [
              {'lat': site.lat, 'lon': site.lon},
            ],
            'variables': apiVariables,
          }),
        )
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) {
      throw http.ClientException('Weather API returned HTTP ${response.statusCode}');
    }

    final parsed = parseWeatherResponse(response.body);
    final returned = {for (final r in parsed) ...r.values.keys};
    if (parsed.isNotEmpty) {
      final missing = [for (final v in apiVariables) if (!returned.contains(v)) v];
      if (missing.isNotEmpty) {
        throw NoForecastData(
          'The forecast API returned no data for ${missing.join(', ')}. '
          'Check the variable names in assets/thresholds.csv.',
        );
      }
    }
    final all = withDerivedVariables(parsed, variables);
    final rows = [
      for (final r in all)
        if (!r.time.isBefore(from) && !r.time.isAfter(to)) r,
    ];
    if (rows.isEmpty) {
      final range = site.rangeLabel;
      throw NoForecastData(
        'The forecast API has no data for ${site.label} '
        '(${site.lat}, ${site.lon}) in this period. '
        '${range == null ? 'Check the coordinates in assets/sites.csv.' : 'Data is expected from $range.'}',
      );
    }
    return ForecastSnapshot(
      siteId: site.id,
      from: from,
      to: to,
      fetchedAt: DateTime.now().toUtc(),
      rows: rows,
    );
  } finally {
    if (client == null) httpClient.close();
  }
}

/// Parses `assets/demo_forecast.json`: the organisers' forecast for each
/// scenario period, fetched once from their API (tool/fetch_demo_forecast.py).
/// Each period has one site's values, one list per variable at a fixed step.
List<ForecastSnapshot> parseBundledForecast(String json, Set<String> wanted) {
  final d = jsonDecode(json) as Map<String, dynamic>;
  final fetchedAt = DateTime.parse(d['fetchedAt'] as String).toUtc();
  final periods = (d['periods'] as List<dynamic>?) ?? [d];
  return [
    for (final p in periods) _bundledPeriod(p as Map<String, dynamic>, fetchedAt, wanted),
  ];
}

ForecastSnapshot _bundledPeriod(Map<String, dynamic> p, DateTime fetchedAt, Set<String> wanted) {
  final start = p['start'] as int;
  final step = p['stepMs'] as int;
  final vars = (p['vars'] as Map<String, dynamic>).map(
    (k, v) => MapEntry(k, (v as List<dynamic>).map((x) => (x as num?)?.toDouble()).toList()),
  );
  final length = vars.values.first.length;
  final rows = [
    for (var i = 0; i < length; i++)
      WeatherRow(
        time: DateTime.fromMillisecondsSinceEpoch(start + i * step, isUtc: true),
        values: {
          for (final e in vars.entries)
            if (e.value[i] != null) e.key: e.value[i]!,
        },
      ),
  ];
  final all = withDerivedVariables(rows, wanted);
  return ForecastSnapshot(
    siteId: p['siteId'] as String,
    // The first hour only feeds hourly sums.
    from: all.first.time.add(const Duration(hours: 1)),
    to: all.last.time,
    fetchedAt: fetchedAt,
    rows: all,
    fromCache: true,
    bundled: true,
    synthetic: p['synthetic'] == true,
  );
}

/// Last forecasts kept on the phone for checks without a connection.
class ForecastCache {
  static const _key = 'forecast_snapshots';
  static const _maxSnapshots = 6;

  /// Forecasts shipped with the app, used when nothing fresher covers a check.
  List<ForecastSnapshot> bundled = [];

  Future<List<ForecastSnapshot>> _load(SharedPreferences prefs) async {
    final raw = prefs.getStringList(_key) ?? const [];
    final snapshots = <ForecastSnapshot>[];
    for (final item in raw) {
      try {
        snapshots.add(
          ForecastSnapshot.fromJson(jsonDecode(item) as Map<String, dynamic>),
        );
      } on Object {
        // Skip entries written by an older app version.
      }
    }
    return snapshots;
  }

  Future<void> save(ForecastSnapshot snapshot) async {
    final prefs = await SharedPreferences.getInstance();
    final kept = (await _load(prefs))
        .where((s) => !snapshot.covers(s.siteId, s.from, s.to, s.variables))
        .take(_maxSnapshots - 1);
    await prefs.setStringList(_key, [
      jsonEncode(snapshot.toJson()),
      for (final s in kept) jsonEncode(s.toJson()),
    ]);
  }

  /// The synthetic data for [siteId], when it is the fake test site.
  ForecastSnapshot? syntheticFor(String siteId) {
    for (final b in bundled) {
      if (b.synthetic && b.siteId == siteId) return b;
    }
    return null;
  }

  Future<ForecastSnapshot?> findCovering(
    String siteId,
    DateTime from,
    DateTime to,
    Set<String> variables,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    for (final s in await _load(prefs)) {
      if (s.covers(siteId, from, to, variables)) return s.slice(from, to);
    }
    for (final b in bundled) {
      if (b.covers(siteId, from, to, variables)) return b.slice(from, to);
    }
    return null;
  }
}

/// Fetches live, saves the result, and falls back to a saved copy offline.
Future<ForecastSnapshot> loadForecast({
  required Site site,
  required DateTime from,
  required DateTime to,
  required Set<String> variables,
  required ForecastCache cache,
}) async {
  // The fake test site never calls the API: its only weather is synthetic.
  final fake = cache.syntheticFor(site.id);
  if (fake != null) {
    final slice = fake.slice(from, to);
    if (slice.rows.isEmpty) {
      throw NoForecastData('The fake test site only has synthetic data from '
          '${site.rangeLabel ?? 'February 2026'}.');
    }
    return slice;
  }
  if (!useWeatherApi) {
    final cached = await cache.findCovering(site.id, from, to, variables);
    if (cached == null) throw const NoForecastData('The weather API is switched off and no saved copy covers this.');
    return cached;
  }
  try {
    final snapshot = await fetchForecast(
      site: site,
      from: from,
      to: to,
      variables: variables,
    );
    await cache.save(snapshot);
    return snapshot;
  } on NoForecastData {
    rethrow;
  } catch (_) {
    final cached = await cache.findCovering(site.id, from, to, variables);
    if (cached == null) rethrow;
    return cached;
  }
}
