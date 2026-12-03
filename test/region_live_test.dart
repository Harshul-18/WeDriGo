// The nearby-weather check against the real forecast API, for ranges of up to
// 7 days. Skipped unless asked for:
//
//   flutter test test/region_live_test.dart --dart-define=LIVE_API=true
//
// Downloads about 80 MB in total (at most 50 MB per area).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wedrigo/core/region.dart';
import 'package:wedrigo/core/rules.dart';

const bool live = bool.fromEnvironment('LIVE_API');

void main() {
  final sites = parseSitesCsv(File('assets/sites.csv').readAsStringSync());
  final tasks = parseThresholdsCsv(File('assets/thresholds.csv').readAsStringSync()).tasks;
  final site = sites['suderdeich']!;
  final task = tasks['blade_replacement']!;
  final start = DateTime.utc(2025, 1, 2, 8);

  for (final days in [1, 3, 7]) {
    test(
      '$days-day range: each area below 50 MB',
      () async {
        final r = await checkRegion(
          site: site,
          limits: task.limits,
          from: start.subtract(const Duration(hours: 4)),
          to: start.add(Duration(days: days)),
          earliest: start.subtract(const Duration(hours: 4)),
          taskFrom: start,
          taskTo: start.add(task.window!),
        );
        // ignore: avoid_print
        print('$days d: flow from ${r.flowFrom?.round()}°, ${r.warnings.length} warning(s)\n  '
            '${r.requests.join('\n  ')}');
        expect(r.problems, isEmpty);
        expect(r.requests, hasLength(2));
        for (final q in r.requests) {
          expect(q.bytes, lessThan(DownloadBudget.standard.maxBytes), reason: '$q');
          expect(q.pointsReturned, greaterThan(0));
        }
      },
      skip: live ? false : 'Run with --dart-define=LIVE_API=true',
      timeout: const Timeout(Duration(minutes: 10)),
    );
  }
}
