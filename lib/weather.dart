import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

const String _weatherHost =
    'https://fnsbxsrvsdsdojwe01-g3d8a4ajdmg4dtaw.westeurope-01.azurewebsites.net';
const String _weatherPath = '/api/timeseries/simulation/json';

/// The weather API sends no CORS headers, so browsers block direct calls.
/// On web the request goes to the page's own origin instead, where the
/// dev server forwards `/api/` to [_weatherHost] (see web_dev_config.yaml).
Uri get _weatherEndpoint =>
    kIsWeb ? Uri.base.resolve(_weatherPath) : Uri.parse('$_weatherHost$_weatherPath');

const List<String> _weatherVariables = [
  'ws_100m',
  'wg_100m',
  'lpi',
  'tp',
  't_2m',
  'r_50m',
];

/// One 10-minute weather observation/forecast row.
class WeatherRow {
  final DateTime time;
  final Map<String, double> values;

  const WeatherRow({
    required this.time,
    required this.values,
  });
}

/// Fetches 10-minute weather timeseries for [lat]/[lon] between [from] and [to].
Future<List<WeatherRow>> fetchWeather({
  required double lat,
  required double lon,
  required DateTime from,
  required DateTime to,
  http.Client? client,
}) async {
  final httpClient = client ?? http.Client();
  try {
    final response = await httpClient
        .post(
          _weatherEndpoint,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'from': from.toUtc().millisecondsSinceEpoch,
            'to': to.toUtc().millisecondsSinceEpoch,
            'coordinates': [
              {'lat': lat, 'lon': lon},
            ],
            'variables': _weatherVariables,
          }),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode != 200) {
      throw Exception('Weather API error: HTTP ${response.statusCode}');
    }

    return parseWeatherResponse(response.body);
  } finally {
    if (client == null) {
      httpClient.close();
    }
  }
}

/// Parses the API JSON body into chronologically sorted [WeatherRow]s.
List<WeatherRow> parseWeatherResponse(String body) {
  final decoded = jsonDecode(body) as Map<String, dynamic>;
  final data = decoded['data'] as List<dynamic>?;
  if (data == null || data.isEmpty) {
    return [];
  }

  final firstSite = data.first as Map<String, dynamic>;
  final variables = firstSite['variables'] as List<dynamic>? ?? const [];

  final Map<DateTime, Map<String, double>> byTime = {};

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

      final time = DateTime.parse(dateStr).toUtc();
      byTime.putIfAbsent(time, () => {})[name] = numVal.toDouble();
    }
  }

  final times = byTime.keys.toList()..sort();
  return [
    for (final t in times) WeatherRow(time: t, values: byTime[t]!),
  ];
}

Future<void> main() async {
  final now = DateTime.now().toUtc();
  final rows = await fetchWeather(
    lat: 52.27,
    lon: 7.444,
    from: DateTime.utc(2025, 1, 1),
    to: DateTime.utc(2025, 1, 2),
  );
  print('rows: ${rows.length}');
  for (final row in rows.take(5)) {
    print('${row.time.toIso8601String()} ${row.values}');
  }
}