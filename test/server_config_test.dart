import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wedrigo/data/server_config.dart';
import 'package:wedrigo/core/weather.dart';

/// Serves the real asset files from disk.
class _DiskBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async =>
      ByteData.sublistView(await File(key).readAsBytes());
}

String _asset(String name) => File('assets/$name').readAsStringSync();

Map<String, dynamic> _serverBody({String? sites}) => {
      'thresholdsCsv': _asset('thresholds.csv'),
      'sitesCsv': sites ?? _asset('sites.csv').replaceFirst('\nsuderdeich,Suderdeich,', '\nsuderdeich,Suderdeich (server),'),
      'taskSettingsCsv': _asset('task_settings.csv'),
      'weatherEndpoint': 'https://example.test/forecast',
      'version': 'abcd1234',
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('uses and saves the server copy, sending the token header', () async {
    late http.Request seen;
    final config = await loadAppConfig(
      server: 'https://srv.test',
      bundle: _DiskBundle(),
      client: MockClient((request) async {
        seen = request;
        return http.Response.bytes(utf8.encode(jsonEncode(_serverBody())), 200);
      }),
    );
    expect(seen.url.toString(), 'https://srv.test/config');
    expect(config.source, ConfigSource.server);
    expect(config.weatherEndpoint, 'https://example.test/forecast');
    final rules = config.toRuleSet();
    expect(rules.sites.values.first.label, 'Suderdeich (server)');
    expect(rules.notes.last, contains('vabcd1234'));

    // Offline next start: the saved copy is used.
    final offline = await loadAppConfig(
      server: 'https://srv.test',
      bundle: _DiskBundle(),
      client: MockClient((_) async => throw const SocketException('offline')),
    );
    expect(offline.source, ConfigSource.saved);
    expect(offline.toRuleSet().sites.values.first.label, 'Suderdeich (server)');
    expect(offline.label, contains('Server not reachable'));
  });

  test('a broken server file is ignored, never saved', () async {
    final config = await loadAppConfig(
      server: 'https://srv.test',
      bundle: _DiskBundle(),
      client: MockClient((_) async =>
          http.Response(jsonEncode(_serverBody(sites: 'id,label\nx,X')), 200)),
    );
    expect(config.source, ConfigSource.bundled);
    expect(config.weatherEndpoint, defaultWeatherEndpoint);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('server_config'), isNull);
  });

  test('without a server the built-in files are used', () async {
    final config = await loadAppConfig(server: '', bundle: _DiskBundle());
    expect(config.source, ConfigSource.bundled);
    expect(config.toRuleSet().tasks, isNotEmpty);
  });
}
