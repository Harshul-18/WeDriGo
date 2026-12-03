// Regional part of the yellow warning: the weather around the site.
//
// The yellow warning (engine.dart) looks at the site's own forecast from 4 h
// before to 4 h after the planned work. This file looks at the same hours,
// but at nearby grid points of the organisers' API:
//
// - Wind gusts, precipitation and lightning: only upstream, in a box that
//   reaches [upstreamLengthKm] against the flow and [upstreamHalfWidthKm] to
//   either side. The flow is the mean wind at [flowHeightVariable] at the
//   site during the task. Westerly flow: 50 km to the west, 25 km to the
//   north and south. With no clear flow (calm), a [icingRadiusKm] circle.
// - Ice on the blades: every direction, within [icingRadiusKm].
//
// Like the yellow warning, a limit exceeded anywhere there never changes Go,
// Delay or No-Go. It shows the same yellow warning and the earliest safe start
// in the next 7 days.
//
// Each area's download stays within a [DownloadBudget] of 50 MB. The sampling
// spacing is chosen from an estimate of the response size (about 45 bytes per
// value, measured on 3 December 2026); the API's grid is about 3 km. Up to
// 7 days of hours fit on the full grid (live test: 39.9 MB for the upstream
// box, test/region_live_test.dart).
import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import 'engine.dart';
import 'rules.dart';
import 'weather.dart';
import '../l10n/tr.dart';

const double upstreamLengthKm = 50;
const double upstreamHalfWidthKm = 25;
const double icingRadiusKm = 25;

/// Wind that gives the flow direction. The highest level the API has: less
/// slowed and turned by the ground than the hub-height wind, so closer to the
/// flow that carries showers and thunderstorms.
const String flowDirectionVariable = 'wd_200m';
const String flowSpeedVariable = 'ws_200m';

/// Below this mean speed (m/s) the flow has no clear direction; the upstream
/// check then looks in every direction within [icingRadiusKm].
const double calmFlowSpeed = 1.0;

/// How much one area may download.
class DownloadBudget {
  /// Hard limit for the area's download, in bytes.
  final int maxBytes;

  /// Most grid points for the area.
  final int maxPoints;

  const DownloadBudget({required this.maxBytes, required this.maxPoints});

  /// What the planner aims for: 10 % below [maxBytes], because the size is
  /// estimated before the download.
  int get target => maxBytes * 9 ~/ 10;

  /// At most 50 MB per area, down to the API's 3 km grid (289 points in the
  /// upstream box), sent as parallel requests of [regionChunkPoints].
  static const standard = DownloadBudget(maxBytes: 50000000, maxPoints: 400);

  /// The default: at most 5 MB and 36 points per area (about every 10 km
  /// across the 50 km box). Weather coming from 50 km away does not need the
  /// 3 km grid, and the check answers in seconds instead of ~20 s.
  static const fast = DownloadBudget(maxBytes: 5000000, maxPoints: 36);
}

/// Most points in one request; more points are split into parallel requests
/// so a large download does not take much longer than a small one.
const int regionChunkPoints = 81;

/// Spacing of the API's grid, about 3 km. Sampling finer gives no new data.
const double apiGridKm = 3;

/// Measured response size: 45.2 bytes per value; 48 leaves room for longer
/// numbers. Each point also carries its coordinates and variable names.
const int _bytesPerValue = 48;
const int _bytesPerPoint = 200;
const int _bytesPerSeries = 40;
const int _bytesEnvelope = 200;

/// Gusts, precipitation and lightning: checked upstream.
bool isUpstreamVariable(String v) => v.startsWith('wg_') || v == 'lpi' || v == 'tp' || v == 'tp_1h';

/// Ice on the blades: checked all around.
bool isIcingVariable(String v) => v.startsWith('ia_');

class GeoPoint {
  final double lat;
  final double lon;
  const GeoPoint(this.lat, this.lon);

  @override
  bool operator ==(Object other) => other is GeoPoint && other.lat == lat && other.lon == lon;

  @override
  int get hashCode => Object.hash(lat, lon);
}

const double _kmPerDegree = 111.32;

/// [origin] moved [eastKm] east and [northKm] north (flat earth; fine at 50 km).
GeoPoint offsetKm(GeoPoint origin, double eastKm, double northKm) {
  final lat = origin.lat + northKm / _kmPerDegree;
  final lon = origin.lon + eastKm / (_kmPerDegree * math.cos(origin.lat * math.pi / 180));
  return GeoPoint(_round5(lat), _round5(lon));
}

double _round5(double v) => (v * 1e5).roundToDouble() / 1e5;

/// Distance in km and bearing in degrees (0 = north, 90 = east) from [a] to [b].
({double km, double bearing}) distanceAndBearing(GeoPoint a, GeoPoint b) {
  final north = (b.lat - a.lat) * _kmPerDegree;
  final east = (b.lon - a.lon) * _kmPerDegree * math.cos(a.lat * math.pi / 180);
  final km = math.sqrt(north * north + east * east);
  final bearing = (math.atan2(east, north) * 180 / math.pi + 360) % 360;
  return (km: km, bearing: bearing);
}

/// "west", "north-east", ... for a bearing in degrees.
String compassName(double bearing) {
  const names = ['north', 'north-east', 'east', 'south-east', 'south', 'south-west', 'west', 'north-west'];
  return tr(names[((bearing % 360) / 45).round() % 8]);
}

/// Points in the upstream box, [divisions] steps along and across it.
///
/// [flowFrom] is the meteorological wind direction: where the wind comes
/// from (270 = westerly). The box runs from the site [upstreamLengthKm] in
/// that direction and [upstreamHalfWidthKm] to each side.
List<GeoPoint> upstreamBox(GeoPoint site, double flowFrom, int divisions) {
  final rad = flowFrom * math.pi / 180;
  // Unit vectors (east, north): towards where the wind comes from, and across.
  final ue = math.sin(rad), un = math.cos(rad);
  final pe = math.cos(rad), pn = -math.sin(rad);
  final step = upstreamLengthKm / divisions;
  final across = 2 * upstreamHalfWidthKm / divisions;
  return [
    for (var i = 0; i <= divisions; i++)
      for (var j = 0; j <= divisions; j++)
        offsetKm(
          site,
          ue * i * step + pe * (j * across - upstreamHalfWidthKm),
          un * i * step + pn * (j * across - upstreamHalfWidthKm),
        ),
  ];
}

/// Points on a square grid of [divisions] steps across the circle's
/// diameter, inside [radiusKm] of [site]. The site is always included.
List<GeoPoint> circlePoints(GeoPoint site, double radiusKm, int divisions) {
  final step = 2 * radiusKm / divisions;
  final half = divisions / 2;
  final points = <GeoPoint>[];
  for (var i = 0; i <= divisions; i++) {
    for (var j = 0; j <= divisions; j++) {
      final east = (i - half) * step, north = (j - half) * step;
      if (math.sqrt(east * east + north * north) <= radiusKm + 1e-9) {
        points.add(offsetKm(site, east, north));
      }
    }
  }
  return points;
}

/// Ten-minute steps from [from] to [to], both included.
int stepCount(DateTime from, DateTime to) =>
    to.difference(from).inMinutes ~/ forecastStep.inMinutes + 1;

/// Estimated response size for [points] × [variables] over [steps] steps.
int estimateResponseBytes(int points, int variables, int steps) =>
    _bytesEnvelope + points * (_bytesPerPoint + variables * (_bytesPerSeries + steps * _bytesPerValue));

/// The sampling for one area: the finest one that keeps the estimated
/// download within [budget]. [pointsFor] makes the points for a number of
/// divisions, at most one per [apiGridKm] across [extentKm]. Null when even
/// one division (the corners only) is too big.
({List<GeoPoint> points, int divisions, int estimatedBytes})? planSampling({
  required List<GeoPoint> Function(int divisions) pointsFor,
  required double extentKm,
  required int variables,
  required int steps,
  required DownloadBudget budget,
}) {
  final finest = math.max(1, (extentKm / apiGridKm).floor());
  for (var d = finest; d >= 1; d--) {
    final points = pointsFor(d);
    if (points.length > budget.maxPoints) continue;
    // Each request of [regionChunkPoints] has its own envelope.
    final requests = (points.length / regionChunkPoints).ceil();
    final bytes = estimateResponseBytes(points.length, variables, steps) + (requests - 1) * _bytesEnvelope;
    if (bytes <= budget.target) return (points: points, divisions: d, estimatedBytes: bytes);
  }
  return null;
}

/// One grid point's forecast.
class RegionPoint {
  /// The API grid point the request snapped to.
  final GeoPoint point;
  final List<WeatherRow> rows;
  const RegionPoint(this.point, this.rows);
}

/// Parses a multi-point API response. Points that snap to the same grid
/// point are kept once; points outside the API's area are dropped.
List<RegionPoint> parseRegionResponse(String body) {
  final decoded = jsonDecode(body) as Map<String, dynamic>;
  final data = decoded['data'] as List<dynamic>? ?? const [];
  final seen = <GeoPoint>{};
  final result = <RegionPoint>[];
  for (final raw in data) {
    final entry = raw as Map<String, dynamic>;
    final nearest = entry['nearestCoordinate'] as Map<String, dynamic>?;
    if (nearest == null) continue;
    final point = GeoPoint((nearest['lat'] as num).toDouble(), (nearest['lon'] as num).toDouble());
    if (!seen.add(point)) continue;
    final byTime = <DateTime, Map<String, double>>{};
    for (final rawVar in entry['variables'] as List<dynamic>? ?? const []) {
      final v = rawVar as Map<String, dynamic>;
      final name = v['name'] as String?;
      if (name == null) continue;
      for (final rawPoint in v['series'] as List<dynamic>? ?? const []) {
        final p = rawPoint as Map<String, dynamic>;
        final date = p['date'] as String?;
        final value = p['value'] as num?;
        if (date == null || value == null) continue;
        byTime.putIfAbsent(DateTime.parse(date).toUtc(), () => {})[name] = value.toDouble();
      }
    }
    final times = byTime.keys.toList()..sort();
    result.add(RegionPoint(point, [for (final t in times) WeatherRow(time: t, values: byTime[t]!)]));
  }
  return result;
}

/// What one area's download asked for and got.
class RegionRequest {
  final String area;
  final int pointsAsked;
  final int pointsReturned;
  final double spacingKm;
  final int estimatedBytes;
  final int bytes;

  /// Parallel requests the points were split into.
  final int requests;
  final Duration took;

  const RegionRequest({
    required this.area,
    required this.pointsAsked,
    required this.pointsReturned,
    required this.spacingKm,
    required this.estimatedBytes,
    required this.bytes,
    this.requests = 1,
    required this.took,
  });

  @override
  String toString() => '$area: $pointsAsked points every ${spacingKm.toStringAsFixed(1)} km '
      '($pointsReturned grid points, $requests request(s)), '
      '${(bytes / 1e6).toStringAsFixed(2)} MB (estimated ${(estimatedBytes / 1e6).toStringAsFixed(2)} MB), '
      '${took.inMilliseconds} ms';
}

/// Fetches [points] in parallel requests of at most [regionChunkPoints].
/// Grid points that two requests share are kept once.
Future<({List<RegionPoint> points, int bytes, int requests, Duration took})> fetchRegionChunked({
  required List<GeoPoint> points,
  required Set<String> apiVariables,
  required DateTime from,
  required DateTime to,
  http.Client? client,
}) async {
  final watch = Stopwatch()..start();
  final chunks = [
    for (var i = 0; i < points.length; i += regionChunkPoints)
      points.sublist(i, math.min(i + regionChunkPoints, points.length)),
  ];
  final parts = await Future.wait([
    for (final c in chunks)
      fetchRegion(points: c, apiVariables: apiVariables, from: from, to: to, client: client),
  ]);
  final seen = <GeoPoint>{};
  return (
    points: [for (final p in parts) for (final r in p.points) if (seen.add(r.point)) r],
    bytes: parts.fold(0, (sum, p) => sum + p.bytes),
    requests: chunks.length,
    took: watch.elapsed,
  );
}

/// Posts one multi-point request for [apiVariables] from [from] to [to].
Future<({List<RegionPoint> points, int bytes, Duration took})> fetchRegion({
  required List<GeoPoint> points,
  required Set<String> apiVariables,
  required DateTime from,
  required DateTime to,
  http.Client? client,
}) async {
  if (phoneDataOff) throw const NoDataSignal();
  final httpClient = client ?? http.Client();
  final watch = Stopwatch()..start();
  try {
    final response = await httpClient
        .post(
          weatherUri(),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'from': from.toUtc().millisecondsSinceEpoch,
            'to': to.toUtc().millisecondsSinceEpoch,
            'coordinates': [for (final p in points) {'lat': p.lat, 'lon': p.lon}],
            'variables': (apiVariables.toList()..sort()),
          }),
        )
        .timeout(const Duration(seconds: 60));
    if (response.statusCode != 200) {
      throw http.ClientException('Weather API returned HTTP ${response.statusCode}');
    }
    return (
      points: parseRegionResponse(response.body),
      bytes: response.bodyBytes.length,
      took: watch.elapsed,
    );
  } finally {
    if (client == null) httpClient.close();
  }
}

/// Mean flow direction (where the wind comes from, degrees) and speed over
/// [rows]: the average of the wind vectors, so 350° and 10° give 0°.
({double from, double speed})? meanFlow(List<WeatherRow> rows) {
  var east = 0.0, north = 0.0;
  var n = 0;
  for (final r in rows) {
    final dir = r.values[flowDirectionVariable];
    final speed = r.values[flowSpeedVariable];
    if (dir == null || speed == null) continue;
    final rad = dir * math.pi / 180;
    east += speed * math.sin(rad);
    north += speed * math.cos(rad);
    n++;
  }
  if (n == 0) return null;
  final speed = math.sqrt(east * east + north * north) / n;
  final from = (math.atan2(east, north) * 180 / math.pi + 360) % 360;
  return (from: from, speed: speed);
}

enum RegionArea {
  upstream('upstream'),
  aroundForIcing('within 25 km');

  final String label;
  const RegionArea(this.label);
}

/// A limit exceeded at a nearby grid point.
class RegionWarning {
  final RegionArea area;

  /// The first step with a breach, and the breaches at the nearest point.
  final StepCheck step;
  final GeoPoint point;
  final double distanceKm;

  /// From the site to [point].
  final double bearing;

  const RegionWarning({
    required this.area,
    required this.step,
    required this.point,
    required this.distanceKm,
    required this.bearing,
  });
}

/// The earliest step in [from, to] (and not before [earliest]) where a limit
/// in [limits] is exceeded at any of [points]. At that step the point nearest
/// to [site] is reported. A missing value does not count as exceeded.
RegionWarning? firstRegionBreach({
  required RegionArea area,
  required GeoPoint site,
  required List<RegionPoint> points,
  required List<LimitRule> limits,
  required DateTime from,
  required DateTime to,
  required DateTime earliest,
}) {
  RegionWarning? best;
  for (final p in points) {
    for (final row in p.rows) {
      if (row.time.isBefore(from) || row.time.isAfter(to) || row.time.isBefore(earliest)) continue;
      if (best != null && row.time.isAfter(best.step.time)) break;
      final breaches = <LimitBreach>[];
      for (final limit in limits) {
        final value = limit.valueIn(row.values);
        if (value != null && !limit.isSatisfied(value)) breaches.add(LimitBreach(limit, value));
      }
      if (breaches.isEmpty) continue;
      final where = distanceAndBearing(site, p.point);
      if (best == null || row.time.isBefore(best.step.time) || where.km < best.distanceKm) {
        best = RegionWarning(
          area: area,
          step: StepCheck(row.time, breaches),
          point: p.point,
          distanceKm: where.km,
          bearing: where.bearing,
        );
      }
      break;
    }
  }
  return best;
}

/// Result of the regional check for one planned task.
class RegionCheck {
  final List<RegionWarning> warnings;

  /// Mean flow direction during the task (where the wind comes from), or
  /// null when it was not needed or not available.
  final double? flowFrom;

  /// True when the flow was too weak to have a direction, so the upstream
  /// limits were checked within [icingRadiusKm] in every direction.
  final bool calm;

  /// Parts that could not be checked, in plain words.
  final List<String> problems;

  final List<RegionRequest> requests;

  const RegionCheck({
    this.warnings = const [],
    this.flowFrom,
    this.calm = false,
    this.problems = const [],
    this.requests = const [],
  });

  RegionCheck.unavailable(String reason) : this(problems: [reason]);

  /// "Nearby weather not fully checked: ...", or null.
  String? get problemText => problems.isEmpty ? null : trf('Nearby weather not fully checked: {0}', [problems.join(' ')]);
}

/// Checks the weather around [site] for the yellow warning: the same hours
/// ([from] to [to], not before [earliest]) as the site's own warning.
///
/// The flow direction is the mean wind during [taskFrom]–[taskTo]. Each
/// area's download stays within [budget]; the upstream and icing areas load
/// at the same time. A failed download is reported in
/// [RegionCheck.problems] and never stops the check.
Future<RegionCheck> checkRegion({
  required Site site,
  required List<LimitRule> limits,
  required DateTime from,
  required DateTime to,
  required DateTime earliest,
  required DateTime taskFrom,
  required DateTime taskTo,
  DownloadBudget budget = DownloadBudget.standard,
  http.Client? client,
}) async {
  final start = alignToStep(from.isAfter(earliest) ? from : earliest);
  if (start.isAfter(to)) return const RegionCheck();
  final center = GeoPoint(site.lat, site.lon);
  final upstreamLimits = [for (final l in limits) if (isUpstreamVariable(l.sourceVariable)) l];
  final icingLimits = [for (final l in limits) if (isIcingVariable(l.sourceVariable)) l];
  final problems = <String>[];
  final requests = <RegionRequest>[];
  final warnings = <RegionWarning>[];

  Future<void> run({
    required RegionArea area,
    required String label,
    required List<LimitRule> areaLimits,
    required List<GeoPoint> Function(int divisions) pointsFor,
    required double extentKm,
  }) async {
    final apiVariables = apiVariablesFor({for (final l in areaLimits) l.sourceVariable});
    // One hour earlier, so hourly precipitation sums are complete.
    final requestFrom = start.subtract(const Duration(hours: 1));
    final plan = planSampling(
      pointsFor: pointsFor,
      extentKm: extentKm,
      variables: apiVariables.length,
      steps: stepCount(requestFrom, to),
      budget: budget,
    );
    if (plan == null) {
      problems.add(trf('The area {0} is too large to download within {1} MB.', [label, budget.maxBytes ~/ 1000000]));
      return;
    }
    try {
      final got = await fetchRegionChunked(
        points: plan.points,
        apiVariables: apiVariables,
        from: requestFrom,
        to: to,
        client: client,
      );
      requests.add(RegionRequest(
        area: label,
        pointsAsked: plan.points.length,
        pointsReturned: got.points.length,
        spacingKm: extentKm / plan.divisions,
        estimatedBytes: plan.estimatedBytes,
        bytes: got.bytes,
        requests: got.requests,
        took: got.took,
      ));
      if (got.points.isEmpty) {
        problems.add(trf('The forecast API has no data {0}.', [label]));
        return;
      }
      final wanted = {for (final l in areaLimits) l.variable};
      final points = [
        for (final p in got.points) RegionPoint(p.point, withDerivedVariables(p.rows, wanted)),
      ];
      final w = firstRegionBreach(
        area: area,
        site: center,
        points: points,
        limits: areaLimits,
        from: start,
        to: to,
        earliest: earliest,
      );
      if (w != null) warnings.add(w);
    } on Object catch (e) {
      problems.add(trf('Could not load the weather {0} ({1}).', [label, e]));
    }
  }

  double? flowFrom;
  var calm = false;
  Future<void> upstream() async {
    if (upstreamLimits.isEmpty) return;
    ({double from, double speed})? flow;
    try {
      final got = await fetchRegion(
        points: [center],
        apiVariables: {flowDirectionVariable, flowSpeedVariable},
        from: taskFrom,
        to: taskTo,
        client: client,
      );
      if (got.points.isNotEmpty) flow = meanFlow(got.points.first.rows);
    } on Object catch (e) {
      problems.add(trf('Could not load the wind direction ({0}).', [e]));
      return;
    }
    if (flow == null) {
      problems.add(tr('The forecast API has no wind direction for the site.'));
      return;
    }
    if (flow.speed < calmFlowSpeed) {
      calm = true;
      await run(
        area: RegionArea.upstream,
        label: trf('within {0} km (calm, no clear wind direction)', [icingRadiusKm.round()]),
        areaLimits: upstreamLimits,
        pointsFor: (d) => circlePoints(center, icingRadiusKm, d),
        extentKm: 2 * icingRadiusKm,
      );
      return;
    }
    flowFrom = flow.from;
    await run(
      area: RegionArea.upstream,
      label: trf('upstream ({0})', [compassName(flow.from)]),
      areaLimits: upstreamLimits,
      pointsFor: (d) => upstreamBox(center, flow!.from, d),
      extentKm: math.max(upstreamLengthKm, 2 * upstreamHalfWidthKm),
    );
  }

  Future<void> icing() async {
    if (icingLimits.isEmpty) return;
    await run(
      area: RegionArea.aroundForIcing,
      label: trf('within {0} km for icing', [icingRadiusKm.round()]),
      areaLimits: icingLimits,
      pointsFor: (d) => circlePoints(center, icingRadiusKm, d),
      extentKm: 2 * icingRadiusKm,
    );
  }

  await Future.wait([upstream(), icing()]);
  warnings.sort((a, b) => a.step.time.compareTo(b.step.time));
  return RegionCheck(
    warnings: warnings,
    flowFrom: flowFrom,
    calm: calm,
    problems: problems,
    requests: requests,
  );
}

// ---------------------------------------------------------------------------
// The 7-day suggestion.
//
// The upstream box depends on the wind during each candidate slot, so it
// cannot be known before the search. [loadRegionField] downloads, once, every
// point any box can reach: a circle of [fieldRadiusKm] (the box's far corners,
// sqrt(50² + 25²) ≈ 56 km), plus the icing circle and the site's 200 m wind.
// [RegionField.breachIn] then keeps only the points inside the slot's own box.
// ---------------------------------------------------------------------------

/// Farthest point of any upstream box from the site.
final double fieldRadiusKm =
    math.sqrt(upstreamLengthKm * upstreamLengthKm + upstreamHalfWidthKm * upstreamHalfWidthKm);

/// Grid points snap up to about half the grid spacing away, as in [checkRegion].
const double _snapToleranceKm = apiGridKm / 2;

/// True when [point] lies in the upstream box of [site] for flow from
/// [flowFrom] degrees: 0–50 km against the flow, at most 25 km to the side.
bool inUpstreamBox(GeoPoint site, GeoPoint point, double flowFrom) {
  final north = (point.lat - site.lat) * _kmPerDegree;
  final east = (point.lon - site.lon) * _kmPerDegree * math.cos(site.lat * math.pi / 180);
  final rad = flowFrom * math.pi / 180;
  final along = east * math.sin(rad) + north * math.cos(rad);
  final across = east * math.cos(rad) - north * math.sin(rad);
  return along >= -_snapToleranceKm &&
      along <= upstreamLengthKm + _snapToleranceKm &&
      across.abs() <= upstreamHalfWidthKm + _snapToleranceKm;
}

/// The weather around a site over a long period, for the 7-day search.
class RegionField {
  final GeoPoint site;

  /// Wind at [flowDirectionVariable] / [flowSpeedVariable] at the site, by time (ms).
  final Map<int, WeatherRow> flowByTime;

  /// Times (ms, sorted) where a gust, rain or lightning limit breaks, per point.
  final Map<GeoPoint, List<int>> upstreamBreaches;

  /// Times (ms) where ice on the blades breaks at any point within [icingRadiusKm].
  final Set<int> icingBreaches;

  final List<String> problems;
  final List<RegionRequest> requests;

  const RegionField({
    required this.site,
    required this.flowByTime,
    required this.upstreamBreaches,
    required this.icingBreaches,
    this.problems = const [],
    this.requests = const [],
  });

  /// Mean flow during [slot], or null without wind data.
  ({double from, double speed})? flowIn(TimeSlot slot) => meanFlow([
        for (var t = slot.start; t.isBefore(slot.end); t = t.add(forecastStep))
          ?flowByTime[t.millisecondsSinceEpoch],
      ]);

  /// True when a limit breaks during [slot] in the slot's upstream box (or
  /// within [icingRadiusKm] when calm), or ice within [icingRadiusKm].
  bool breachIn(TimeSlot slot) {
    for (var t = slot.start; t.isBefore(slot.end); t = t.add(forecastStep)) {
      if (icingBreaches.contains(t.millisecondsSinceEpoch)) return true;
    }
    if (upstreamBreaches.isEmpty) return false;
    final flow = flowIn(slot);
    final calm = flow == null || flow.speed < calmFlowSpeed;
    final from = slot.start.millisecondsSinceEpoch, to = slot.end.millisecondsSinceEpoch;
    for (final e in upstreamBreaches.entries) {
      final inside = calm
          ? distanceAndBearing(site, e.key).km <= icingRadiusKm + _snapToleranceKm
          : inUpstreamBox(site, e.key, flow.from);
      if (!inside) continue;
      // First breach at or after the slot start.
      final times = e.value;
      var lo = 0, hi = times.length;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (times[mid] < from) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      if (lo < times.length && times[lo] < to) return true;
    }
    return false;
  }

  /// Field for a site with no nearby data (nothing ever breaks).
  factory RegionField.empty(GeoPoint site, List<String> problems) => RegionField(
        site: site,
        flowByTime: const {},
        upstreamBreaches: const {},
        icingBreaches: const {},
        problems: problems,
      );
}

/// Downloads the weather around [site] from [from] to [to] for the 7-day
/// search: every point within [fieldRadiusKm] for gusts, rain and lightning,
/// within [icingRadiusKm] for ice, and the site's wind. Each area stays
/// within [budget]; the three downloads run at the same time.
Future<RegionField> loadRegionField({
  required Site site,
  required List<LimitRule> limits,
  required DateTime from,
  required DateTime to,
  DownloadBudget budget = DownloadBudget.standard,
  http.Client? client,
}) async {
  final center = GeoPoint(site.lat, site.lon);
  final upstreamLimits = [for (final l in limits) if (isUpstreamVariable(l.sourceVariable)) l];
  final icingLimits = [for (final l in limits) if (isIcingVariable(l.sourceVariable)) l];
  final problems = <String>[];
  final requests = <RegionRequest>[];
  final requestFrom = alignToStep(from).subtract(const Duration(hours: 1));

  /// Breach times (ms) per grid point for [areaLimits] within [radiusKm].
  Future<Map<GeoPoint, List<int>>> area(String label, List<LimitRule> areaLimits, double radiusKm) async {
    if (areaLimits.isEmpty) return const {};
    final apiVariables = apiVariablesFor({for (final l in areaLimits) l.sourceVariable});
    final plan = planSampling(
      pointsFor: (d) => circlePoints(center, radiusKm, d),
      extentKm: 2 * radiusKm,
      variables: apiVariables.length,
      steps: stepCount(requestFrom, to),
      budget: budget,
    );
    if (plan == null) {
      problems.add(trf('The area {0} is too large to download within {1} MB.', [label, budget.maxBytes ~/ 1000000]));
      return const {};
    }
    try {
      final got = await fetchRegionChunked(
        points: plan.points,
        apiVariables: apiVariables,
        from: requestFrom,
        to: to,
        client: client,
      );
      requests.add(RegionRequest(
        area: label,
        pointsAsked: plan.points.length,
        pointsReturned: got.points.length,
        spacingKm: 2 * radiusKm / plan.divisions,
        estimatedBytes: plan.estimatedBytes,
        bytes: got.bytes,
        requests: got.requests,
        took: got.took,
      ));
      if (got.points.isEmpty) problems.add(trf('The forecast API has no data {0}.', [label]));
      final wanted = {for (final l in areaLimits) l.variable};
      return {
        for (final p in got.points)
          p.point: [
            for (final row in withDerivedVariables(p.rows, wanted))
              if (!row.time.isBefore(from) &&
                  !row.time.isAfter(to) &&
                  areaLimits.any((l) {
                    final v = l.valueIn(row.values);
                    return v != null && !l.isSatisfied(v);
                  }))
                row.time.millisecondsSinceEpoch,
          ],
      };
    } on Object catch (e) {
      problems.add(trf('Could not load the weather {0} ({1}).', [label, e]));
      return const {};
    }
  }

  Future<Map<int, WeatherRow>> flow() async {
    if (upstreamLimits.isEmpty) return const {};
    try {
      final got = await fetchRegion(
        points: [center],
        apiVariables: {flowDirectionVariable, flowSpeedVariable},
        from: from,
        to: to,
        client: client,
      );
      if (got.points.isEmpty) {
        problems.add(tr('The forecast API has no wind direction for the site.'));
        return const {};
      }
      return {for (final r in got.points.first.rows) r.time.millisecondsSinceEpoch: r};
    } on Object catch (e) {
      problems.add(trf('Could not load the wind direction ({0}).', [e]));
      return const {};
    }
  }

  final results = await Future.wait<Object>([
    area(trf('within {0} km for gusts, rain and lightning', [fieldRadiusKm.round()]), upstreamLimits, fieldRadiusKm),
    area(trf('within {0} km for icing', [icingRadiusKm.round()]), icingLimits, icingRadiusKm),
    flow(),
  ]);
  final upstream = results[0] as Map<GeoPoint, List<int>>;
  final icing = results[1] as Map<GeoPoint, List<int>>;
  return RegionField(
    site: center,
    flowByTime: results[2] as Map<int, WeatherRow>,
    upstreamBreaches: {
      for (final e in upstream.entries)
        if (e.value.isNotEmpty) e.key: e.value,
    },
    icingBreaches: {for (final times in icing.values) ...times},
    problems: problems,
    requests: requests,
  );
}

/// The earliest slot of [required] in [from, to] where every step is in
/// [okTimes] (the site's own limits) and [field] finds no limit broken
/// around the site during the slot.
TimeSlot? earliestSlotClearAround({
  required Set<int> okTimes,
  required RegionField field,
  required DateTime from,
  required DateTime to,
  required Duration required,
}) {
  if (required <= Duration.zero) return null;
  for (var start = alignToStep(from); !start.add(required).isAfter(to); start = start.add(forecastStep)) {
    final slot = TimeSlot(start, start.add(required));
    var ok = true;
    for (var t = start; t.isBefore(slot.end); t = t.add(forecastStep)) {
      if (!okTimes.contains(t.millisecondsSinceEpoch)) {
        ok = false;
        break;
      }
    }
    if (ok && !field.breachIn(slot)) return slot;
  }
  return null;
}
