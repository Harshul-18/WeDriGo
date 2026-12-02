import 'dart:convert';

import 'package:flutter/services.dart' show AssetBundle, rootBundle;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/format.dart';
import '../core/rules.dart';
import '../core/weather.dart' show defaultWeatherEndpoint;

/// Base URL of the WeDriGo Cloudflare Worker (`deploy/worker.js`), passed
/// with `--dart-define=WEDRIGO_SERVER=https://wedrigo.<account>.workers.dev`.
const String serverUrl = String.fromEnvironment('WEDRIGO_SERVER');

/// Access token the Worker checks, `--dart-define=WEDRIGO_TOKEN=...`.
/// It ships inside the app, so it only keeps out casual visitors.
const String serverToken = String.fromEnvironment('WEDRIGO_TOKEN');

Map<String, String> get serverHeaders =>
    serverToken.isEmpty ? const {} : const {'X-WeDriGo-Token': serverToken};

enum ConfigSource { server, saved, bundled }

/// The settings the app runs on: the three CSV files and the weather API.
class AppConfig {
  final String thresholdsCsv;
  final String sitesCsv;
  final String taskSettingsCsv;
  final String weatherEndpoint;
  final String version;
  final ConfigSource source;

  /// When the server copy was downloaded; null for the bundled files.
  final DateTime? fetchedAt;

  const AppConfig({
    required this.thresholdsCsv,
    required this.sitesCsv,
    required this.taskSettingsCsv,
    required this.weatherEndpoint,
    required this.version,
    required this.source,
    this.fetchedAt,
  });

  /// One line for the info card, e.g. "Settings from the server (v1a2b3c4d)".
  String? get label => switch (source) {
        ConfigSource.server => 'Settings from the server (v$version).',
        ConfigSource.saved => 'Server not reachable: using saved settings v$version '
            'from ${formatDayTime(fetchedAt!)}.',
        ConfigSource.bundled => serverUrl.isEmpty
            ? null
            : 'Server not reachable and no saved settings: using the files built into the app.',
      };

  RuleSet toRuleSet() {
    final rules = buildRuleSet(
      thresholdsCsv: thresholdsCsv,
      sitesCsv: sitesCsv,
      settingsCsv: taskSettingsCsv,
    );
    final note = label;
    return note == null ? rules : rules.withNote(note);
  }

  Map<String, dynamic> toJson() => {
        'thresholdsCsv': thresholdsCsv,
        'sitesCsv': sitesCsv,
        'taskSettingsCsv': taskSettingsCsv,
        'weatherEndpoint': weatherEndpoint,
        'version': version,
        'fetchedAt': fetchedAt?.toIso8601String(),
      };

  factory AppConfig.fromJson(Map<String, dynamic> json, ConfigSource source) => AppConfig(
        thresholdsCsv: json['thresholdsCsv'] as String,
        sitesCsv: json['sitesCsv'] as String,
        taskSettingsCsv: json['taskSettingsCsv'] as String,
        weatherEndpoint: (json['weatherEndpoint'] as String).trim(),
        version: json['version'] as String? ?? '?',
        source: source,
        fetchedAt: json['fetchedAt'] == null
            ? DateTime.now().toUtc()
            : DateTime.parse(json['fetchedAt'] as String).toUtc(),
      );
}

const String _savedKey = 'server_config';

/// Loads the settings: the server first, then the last saved server copy,
/// then the files built into the app. A server copy is only used and saved
/// when all three CSV files parse, so a broken upload never breaks the app.
Future<AppConfig> loadAppConfig({
  String server = serverUrl,
  http.Client? client,
  AssetBundle? bundle,
  Duration timeout = const Duration(seconds: 5),
}) async {
  final prefs = await SharedPreferences.getInstance();
  if (server.isNotEmpty) {
    final httpClient = client ?? http.Client();
    try {
      final response = await httpClient
          .get(Uri.parse('$server/config'), headers: serverHeaders)
          .timeout(timeout);
      if (response.statusCode == 200) {
        final config = AppConfig.fromJson(
          {...jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>, 'fetchedAt': null},
          ConfigSource.server,
        );
        config.toRuleSet(); // throws on a broken file
        await prefs.setString(_savedKey, jsonEncode(config.toJson()));
        return config;
      }
    } on Object {
      // Offline, slow or broken upload: fall through to the saved copy.
    } finally {
      if (client == null) httpClient.close();
    }
  }

  final saved = prefs.getString(_savedKey);
  if (saved != null) {
    try {
      final config = AppConfig.fromJson(jsonDecode(saved) as Map<String, dynamic>, ConfigSource.saved);
      config.toRuleSet();
      return config;
    } on Object {
      await prefs.remove(_savedKey);
    }
  }

  final assets = bundle ?? rootBundle;
  return AppConfig(
    thresholdsCsv: await assets.loadString('assets/thresholds.csv'),
    sitesCsv: await assets.loadString('assets/sites.csv'),
    taskSettingsCsv: await assets.loadString('assets/task_settings.csv'),
    weatherEndpoint: defaultWeatherEndpoint,
    version: 'built-in',
    source: ConfigSource.bundled,
  );
}
