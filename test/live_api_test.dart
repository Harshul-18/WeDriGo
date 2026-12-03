// Day-of check against the real forecast API. Skipped unless asked for:
//
//   flutter test test/live_api_test.dart --dart-define=LIVE_API=true
//
// For every site in assets/sites.csv it asks for one hour on the site's
// first_day (or 2025-01-01) and checks that every variable used in
// assets/thresholds.csv comes back.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wedrigo/core/rules.dart';
import 'package:wedrigo/core/weather.dart';

const bool live = bool.fromEnvironment('LIVE_API');

void main() {
  final sites = parseSitesCsv(File('assets/sites.csv').readAsStringSync());
  final tasks = parseThresholdsCsv(File('assets/thresholds.csv').readAsStringSync()).tasks;
  final variables = {for (final t in tasks.values) ...t.variables};

  // The fake test site has no API data by design (synthetic, CLAUDE.md §16).
  for (final site in sites.values.where((s) => s.id != 'fake_test_site')) {
    test(
      '${site.label} has data for every threshold variable',
      () async {
        final from = (site.firstDay ?? DateTime.utc(2025, 1, 1)).add(const Duration(hours: 8));
        final snapshot = await fetchForecast(
          site: site,
          from: from,
          to: from.add(const Duration(hours: 1)),
          variables: variables,
        );
        expect(snapshot.rows, isNotEmpty);
        expect(snapshot.variables, containsAll(variables));
      },
      skip: live ? false : 'Run with --dart-define=LIVE_API=true',
      timeout: const Timeout(Duration(seconds: 60)),
    );
  }
}
