// Check against the real forecast API, for every organiser scenario period.
// Skipped unless asked for:
//
//   flutter test test/live_api_test.dart --dart-define=LIVE_API=true
//
// For each scenario in assets/scenarios.csv it asks for the working hours of
// every assessed day at the scenario's site, checks that every variable in
// assets/thresholds.csv comes back, and prints the lpi range and how many
// ia_bld1 values are exactly 0 or tiny (open questions 3 and 5).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wedrigo/core/config.dart';
import 'package:wedrigo/core/format.dart';
import 'package:wedrigo/core/rules.dart';
import 'package:wedrigo/core/scenarios.dart';
import 'package:wedrigo/core/weather.dart';

const bool live = bool.fromEnvironment('LIVE_API');

void main() {
  final sites = parseSitesCsv(File('assets/sites.csv').readAsStringSync());
  final tasks = parseThresholdsCsv(File('assets/thresholds.csv').readAsStringSync()).tasks;
  final scenarios = parseScenariosCsv(File('assets/scenarios.csv').readAsStringSync());
  final variables = {for (final t in tasks.values) ...t.variables};

  test('the request asks for the organisers\' variables, tp for tp_1h', () {
    expect(apiVariablesFor(variables), {'ws_100m', 'wg_100m', 'lpi', 'tp', 'ia_bld1', 't_2m', 'r_100m'});
  });

  for (final s in scenarios) {
    test(
      '${s.id}: ${s.siteId} has data for every variable, every working day',
      () async {
        final site = sites[s.siteId]!;
        final snapshot = await fetchForecast(
          site: site,
          from: siteTimeToUtc(s.dateIni, workStartMinutes),
          to: siteTimeToUtc(s.dateIni.add(Duration(days: s.days - 1)), workEndMinutes),
          variables: variables,
        );
        for (var d = 0; d < s.days; d++) {
          final day = s.dateIni.add(Duration(days: d));
          final from = siteTimeToUtc(day, workStartMinutes), to = siteTimeToUtc(day, workEndMinutes);
          final rows = [for (final r in snapshot.rows) if (!r.time.isBefore(from) && r.time.isBefore(to)) r];
          expect(rows, hasLength(54), reason: '${s.id} ${formatDate(day)}: 9 h of 10-minute steps');
          for (final v in variables) {
            final missing = rows.where((r) => r.values[v] == null).length;
            expect(missing, 0, reason: '${s.id} ${formatDate(day)}: $v missing in $missing steps');
          }
        }
        final lpi = [for (final r in snapshot.rows) r.values['lpi']!];
        final ice = [for (final r in snapshot.rows) r.values['ia_bld1']!];
        // ignore: avoid_print
        print('${s.id}: lpi ${lpi.reduce((a, b) => a < b ? a : b)}–${lpi.reduce((a, b) => a > b ? a : b)}, '
            'ia_bld1 zeros ${ice.where((x) => x == 0).length}, tiny (0–0.01) '
            '${ice.where((x) => x > 0 && x < 0.01).length}, above ${ice.where((x) => x >= 0.01).length}');
      },
      skip: live ? false : 'Run with --dart-define=LIVE_API=true',
      timeout: const Timeout(Duration(seconds: 90)),
    );
  }
}
