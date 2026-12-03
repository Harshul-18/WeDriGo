import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:wedrigo/core/engine.dart';
import 'package:wedrigo/core/explain.dart';
import 'package:wedrigo/core/region.dart';
import 'package:wedrigo/core/rules.dart';
import 'package:wedrigo/core/weather.dart';

const _site = Site(id: 'suderdeich', label: 'Suderdeich', lat: 54.2, lon: 8.9);
const _center = GeoPoint(54.2, 8.9);
final _t0 = DateTime.utc(2025, 1, 2, 8);

final _limits = [
  const LimitRule(
    variable: 'wg_100m',
    op: Comparison.le,
    threshold: 12,
    unit: 'm/s',
  ),
  const LimitRule(variable: 'lpi', op: Comparison.lt, threshold: 25, unit: '%'),
  const LimitRule(
    variable: 'tp_1h',
    op: Comparison.lt,
    threshold: 0.5,
    unit: 'mm',
  ),
  const LimitRule(
    variable: 'ia_bld1',
    op: Comparison.le,
    threshold: 0,
    unit: 'kg/m²',
  ),
  const LimitRule(
    variable: 't_2m',
    op: Comparison.gt,
    threshold: -5,
    unit: '°C',
  ),
];

void main() {
  group('areas', () {
    test(
      'westerly flow: the box lies west of the site, 25 km to each side',
      () {
        final box = upstreamBox(_center, 270, 8);
        expect(box, hasLength(81));
        for (final p in box) {
          final d = distanceAndBearing(_center, p);
          final east = (p.lon - _center.lon) * 111.32 * 0.5850;
          final north = (p.lat - _center.lat) * 111.32;
          expect(
            east,
            inInclusiveRange(-50.1, 0.1),
            reason: 'west of the site',
          );
          expect(north, inInclusiveRange(-25.1, 25.1));
          expect(d.km, lessThanOrEqualTo(56));
        }
      },
    );

    test('northerly flow: the box lies north of the site', () {
      for (final p in upstreamBox(_center, 0, 4)) {
        expect(p.lat, greaterThanOrEqualTo(_center.lat - 1e-6));
      }
    });

    test('icing circle stays within 25 km and includes the site', () {
      final circle = circlePoints(_center, 25, 8);
      expect(circle, contains(_center));
      for (final p in circle) {
        expect(distanceAndBearing(_center, p).km, lessThanOrEqualTo(25.1));
      }
    });

    test('mean flow averages vectors across north', () {
      final rows = [
        WeatherRow(time: _t0, values: {'wd_200m': 350, 'ws_200m': 10}),
        WeatherRow(time: _t0, values: {'wd_200m': 10, 'ws_200m': 10}),
      ];
      final flow = meanFlow(rows)!;
      expect(flow.from < 0.5 || flow.from > 359.5, isTrue);
      expect(compassName(270), 'west');
      expect(compassName(flow.from), 'north');
    });
  });

  group('download size', () {
    // Upstream: wg_100m, lpi, tp. Icing: ia_bld1.
    const budget = DownloadBudget.standard;
    for (final days in [1, 3, 7, 10]) {
      test('$days-day range stays below 50 MB per area', () {
        final steps = stepCount(_t0, _t0.add(Duration(days: days, hours: 1)));
        final box = planSampling(
          pointsFor: (d) => upstreamBox(_center, 270, d),
          extentKm: 50,
          variables: 3,
          steps: steps,
          budget: budget,
        )!;
        final ice = planSampling(
          pointsFor: (d) => circlePoints(_center, 25, d),
          extentKm: 50,
          variables: 1,
          steps: steps,
          budget: budget,
        )!;
        for (final plan in [box, ice]) {
          expect(plan.estimatedBytes, lessThan(budget.maxBytes));
          expect(plan.points.length, lessThanOrEqualTo(budget.maxPoints));
        }
        // Up to 7 days the upstream box keeps (nearly) the API's 3 km grid.
        if (days <= 7) expect(50 / box.divisions, lessThan(3.5));
        // ignore: avoid_print
        print(
          '$days d: box ${box.points.length} pts every '
          '${(50 / box.divisions).toStringAsFixed(1)} km ≈ ${(box.estimatedBytes / 1e6).toStringAsFixed(2)} MB; '
          'ice ${ice.points.length} pts ≈ ${(ice.estimatedBytes / 1e6).toStringAsFixed(2)} MB',
        );
      });
    }

    test('a smaller budget samples more coarsely', () {
      final steps = stepCount(_t0, _t0.add(const Duration(days: 7)));
      int divisions(DownloadBudget b) => planSampling(
        pointsFor: (d) => upstreamBox(_center, 270, d),
        extentKm: 50,
        variables: 3,
        steps: steps,
        budget: b,
      )!.divisions;
      expect(
        divisions(budget),
        greaterThan(
          divisions(const DownloadBudget(maxBytes: 5000000, maxPoints: 400)),
        ),
      );
    });
  });

  group('breach search', () {
    List<WeatherRow> calm({int? gustAtStep, double gust = 15}) => [
      for (var i = 0; i < 30; i++)
        WeatherRow(
          time: _t0.add(forecastStep * i),
          values: {'wg_100m': i == gustAtStep ? gust : 5, 'lpi': 0, 'tp_1h': 0},
        ),
    ];

    test('earliest breach wins, then the nearest point', () {
      final near = offsetKm(_center, -10, 0);
      final far = offsetKm(_center, -40, 0);
      final farEarlier = offsetKm(_center, -45, 5);
      final w = firstRegionBreach(
        area: RegionArea.upstream,
        site: _center,
        points: [
          RegionPoint(far, calm(gustAtStep: 12)),
          RegionPoint(near, calm(gustAtStep: 12)),
          RegionPoint(farEarlier, calm(gustAtStep: 20)),
        ],
        limits: _limits
            .where((l) => isUpstreamVariable(l.sourceVariable))
            .toList(),
        from: _t0,
        to: _t0.add(const Duration(hours: 5)),
        earliest: _t0,
      )!;
      expect(w.step.time, _t0.add(forecastStep * 12));
      expect(w.distanceKm, closeTo(10, 0.2));
      expect(compassName(w.bearing), 'west');
      expect(
        describeRegionWarning(w),
        contains('10 km west of the site (upstream), wind gusts is 15 m/s'),
      );
    });

    test('steps before the lead time do not count', () {
      final w = firstRegionBreach(
        area: RegionArea.upstream,
        site: _center,
        points: [RegionPoint(offsetKm(_center, -10, 0), calm(gustAtStep: 3))],
        limits: [_limits.first],
        from: _t0,
        to: _t0.add(const Duration(hours: 5)),
        earliest: _t0.add(const Duration(hours: 1)),
      );
      expect(w, isNull);
    });
  });

  group('area-aware slot search', () {
    final clearTimes = {
      for (
        var t = _t0;
        !t.isAfter(_t0.add(const Duration(hours: 9)));
        t = t.add(forecastStep)
      )
        t.millisecondsSinceEpoch,
    };

    test('ignores nearby breaches outside the candidate operation slot', () {
      final near = offsetKm(_center, -10, 0);
      final field = RegionField(
        site: _center,
        flowByTime: const {},
        upstreamBreaches: {
          near: [
            _t0.subtract(const Duration(hours: 4)).millisecondsSinceEpoch,
            _t0.add(const Duration(hours: 13)).millisecondsSinceEpoch,
          ],
        },
        icingBreaches: {
          _t0.subtract(const Duration(hours: 4)).millisecondsSinceEpoch,
          _t0.add(const Duration(hours: 13)).millisecondsSinceEpoch,
        },
      );
      final slot = earliestSlotClearAround(
        okTimes: clearTimes,
        field: field,
        from: _t0,
        to: _t0.add(const Duration(hours: 9)),
        required: const Duration(hours: 2),
      );

      expect(slot!.start, _t0);
    });

    test('moves past a nearby breach inside the task slot without a lead-time cutoff', () {
      final field = RegionField(
        site: _center,
        flowByTime: const {},
        upstreamBreaches: const {},
        icingBreaches: {
          _t0.add(const Duration(minutes: 30)).millisecondsSinceEpoch,
        },
      );
      final slot = earliestSlotClearAround(
        okTimes: clearTimes,
        field: field,
        from: _t0,
        to: _t0.add(const Duration(hours: 9)),
        required: const Duration(hours: 1),
      );

      expect(slot!.start, _t0.add(const Duration(minutes: 40)));
    });
  });

  group('checkRegion with a mock API', () {
    /// Westerly flow at the site; a gust of 16 m/s at every point more than
    /// 20 km west at 10:00; ice on the blades 15 km east at 09:00, and ice
    /// 40 km east (outside the circle) at 08:30.
    http.Client mockApi(List<int> sizes) => MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final from = DateTime.fromMillisecondsSinceEpoch(
        body['from'] as int,
        isUtc: true,
      );
      final to = DateTime.fromMillisecondsSinceEpoch(
        body['to'] as int,
        isUtc: true,
      );
      final vars = (body['variables'] as List).cast<String>();
      final data = [
        for (final c
            in (body['coordinates'] as List).cast<Map<String, dynamic>>())
          {
            'coordinate': c,
            'nearestCoordinate': c,
            'variables': [
              for (final v in vars)
                {
                  'name': v,
                  'series': [
                    for (var t = from; !t.isAfter(to); t = t.add(forecastStep))
                      {'date': t.toIso8601String(), 'value': _value(v, c, t)},
                  ],
                },
            ],
          },
      ];
      final out = jsonEncode({
        'from': body['from'],
        'to': body['to'],
        'data': data,
      });
      sizes.add(utf8.encode(out).length);
      return http.Response(out, 200);
    });

    Future<RegionCheck> run(List<int> sizes, {int days = 0}) => checkRegion(
      site: _site,
      limits: _limits,
      from: _t0.subtract(const Duration(hours: 4)),
      to: _t0.add(Duration(days: days, hours: 7)),
      earliest: _t0.subtract(const Duration(hours: 4)),
      taskFrom: _t0,
      taskTo: _t0.add(const Duration(hours: 3)),
      client: mockApi(sizes),
    );

    test('finds the upstream gust and the ice within 25 km', () async {
      final sizes = <int>[];
      final r = await run(sizes);
      expect(r.problems, isEmpty);
      expect(r.flowFrom, closeTo(270, 0.5));
      expect(r.warnings, hasLength(2));
      final ice = r.warnings.firstWhere(
        (w) => w.area == RegionArea.aroundForIcing,
      );
      expect(ice.step.time, DateTime.utc(2025, 1, 2, 9));
      expect(compassName(ice.bearing), 'east');
      final gust = r.warnings.firstWhere((w) => w.area == RegionArea.upstream);
      expect(gust.step.time, DateTime.utc(2025, 1, 2, 10));
      expect(compassName(gust.bearing), 'west');
      expect(gust.distanceKm, greaterThan(20));
      expect(
        sizes.length,
        greaterThan(2),
        reason: 'large areas are split into parallel requests',
      );
    });

    for (final days in [1, 3, 7]) {
      test(
        '$days-day range: each area below 50 MB, the gust is still found',
        () async {
          final r = await run(<int>[], days: days);
          expect(r.problems, isEmpty);
          expect(r.warnings, hasLength(2));
          for (final q in r.requests) {
            expect(
              q.bytes,
              lessThan(DownloadBudget.standard.maxBytes),
              reason: '$q',
            );
          }
          // ignore: avoid_print
          print('$days d: ${r.requests.join(' | ')}');
        },
        timeout: const Timeout(Duration(minutes: 2)),
      );
    }
  });
}

double _value(String variable, Map<String, dynamic> c, DateTime t) {
  final east = ((c['lon'] as num) - 8.9) * 111.32 * 0.585;
  switch (variable) {
    case 'wd_200m':
      return 270;
    case 'ws_200m':
      return 12;
    case 'wg_100m':
      return east < -20 && t == DateTime.utc(2025, 1, 2, 10) ? 16 : 6;
    case 'ia_bld1':
      if (east > 12 && east < 18 && t == DateTime.utc(2025, 1, 2, 9))
        return 0.2;
      if (east > 35 && t == DateTime.utc(2025, 1, 2, 8, 30)) return 0.2;
      return 0;
    default:
      return 0;
  }
}
