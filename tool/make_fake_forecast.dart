// Writes assets/fake_forecast.json: SYNTHETIC weather for the fake test site
// (`fake_test_site` in assets/sites.csv), for checking the UI. Not a forecast.
//
//   dart run tool/make_fake_forecast.dart
//
// Same format as assets/demo_forecast.json (raw API variables, 10-minute
// steps) plus "synthetic": true, which keeps the app off the weather API for
// this site and labels the data as fake on screen.
//
// Each local day has a scenario (see `_scenarios` and CLAUDE.md §16). All
// dates are in February 2026, so local time is CET = UTC+1 throughout.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

const siteId = 'fake_test_site';
const stepMinutes = 10;

/// First step (UTC). The first hour only feeds the hourly rain sums.
final start = DateTime.utc(2026, 1, 31, 23);

/// Last step (UTC), inclusive.
final end = DateTime.utc(2026, 2, 20);

const cetOffset = Duration(hours: 1);

final _random = math.Random(42);

double _noise(double amplitude) => (_random.nextDouble() * 2 - 1) * amplitude;

double _round(double v, [int digits = 1]) => double.parse(v.toStringAsFixed(digits));

/// 0 at 02:00, 1 at 14:00 local: the daily warm, windy afternoon.
double _diurnal(double hour) => (1 - math.cos((hour - 2) / 24 * 2 * math.pi)) / 2;

/// Linear 0→1 between [from] and [to] (hours).
double _ramp(double hour, double from, double to) =>
    hour <= from ? 0 : (hour >= to ? 1 : (hour - from) / (to - from));

class Step {
  double ws = 0, wg = 0, t = 0, d = 0, r50 = 0, tp = 0, lpi = 0, ice = 0;
}

/// Calm February weather: every limit holds with room to spare.
Step calm(double hour) {
  final day = _diurnal(hour);
  final s = Step()
    ..ws = 3 + 2 * day + _noise(0.4)
    ..t = -0.5 + 5 * day + _noise(0.2)
    ..r50 = 86 - 12 * day + _noise(1.5);
  s.wg = s.ws * 1.55 + _noise(0.4);
  s.d = s.t - 3.5;
  return s;
}

/// Day scenarios by local date (day of February 2026). [hour] is local.
final Map<int, void Function(Step s, double hour)> _scenarios = {
  // Wed 4: Go, but gusts close to the 12 m/s limit all day (amber).
  4: (s, hour) {
    final day = _diurnal(hour);
    s.ws = 6.5 + 2 * day + _noise(0.3);
    s.wg = math.min(11.6, 9.8 + 1.6 * day + _noise(0.2));
  },
  // Thu 5: strong wind until about 11:00, calm afternoon. Delay.
  5: (s, hour) {
    final calmDown = _ramp(hour, 10, 11);
    s.ws = (1 - calmDown) * (12.5 + _noise(1)) + calmDown * s.ws;
    s.wg = (1 - calmDown) * (17.5 + _noise(1.5)) + calmDown * s.wg;
  },
  // Fri 6: storm all day and into Saturday morning. No-Go.
  6: (s, hour) {
    s.ws = 15 + 2 * _diurnal(hour) + _noise(1.2);
    s.wg = s.ws * 1.45 + _noise(1);
    s.tp = 0.35 + _noise(0.1);
    s.r50 = 96 + _noise(1);
    s.d = s.t - 0.5;
  },
  // Sat 7: storm ends 08:30, rain until 09:30, then dry. Delay + yellow warning.
  7: (s, hour) {
    final stormEnd = _ramp(hour, 7.5, 8.5);
    s.ws = (1 - stormEnd) * (13.5 + _noise(1)) + stormEnd * s.ws;
    s.wg = (1 - stormEnd) * (19 + _noise(1)) + stormEnd * s.wg;
    if (hour < 9.5) {
      s.tp = 0.4 + _noise(0.05);
      s.r50 = 96 + _noise(1);
      s.d = s.t - 0.5;
    }
  },
  // Sun 8: dry morning, thunderstorm 13:30–15:00. Go + yellow warning.
  8: (s, hour) {
    if (hour >= 13.5 && hour < 15) {
      s.lpi = 25 + _noise(15);
      s.tp = 0.3 + _noise(0.1);
      s.wg = 15 + _noise(2);
      s.ws = 9 + _noise(1);
    }
  },
  // Mon 9: hard frost and ice on the blades, all day. No-Go.
  9: (s, hour) {
    s.t = -8 + 1.5 * _diurnal(hour) + _noise(0.3);
    s.d = s.t - 2.5;
    s.ice = 0.3 + _noise(0.05);
  },
  // Tue 10: frost lifts at about 10:00, then calm.
  10: (s, hour) {
    final thaw = _ramp(hour, 9.5, 10.5);
    if (thaw < 1) {
      s.t = (1 - thaw) * (-7.5 + _noise(0.3)) + thaw * s.t;
      s.d = s.t - 2.5;
      s.ice = (1 - thaw) * 0.3;
    }
  },
};

void main() {
  final vars = <String, List<double>>{
    for (final v in ['ws_100m', 'wg_100m', 't_2m', 'd_2m', 'r_100m', 'tp', 'lpi', 'ia_bld1']) v: [],
  };
  for (var t = start; !t.isAfter(end); t = t.add(const Duration(minutes: stepMinutes))) {
    final local = t.add(cetOffset);
    final hour = local.hour + local.minute / 60;
    final s = calm(hour);
    _scenarios[local.month == 2 ? local.day : -1]?.call(s, hour);
    vars['ws_100m']!.add(_round(math.max(0.2, s.ws)));
    vars['wg_100m']!.add(_round(math.max(s.ws, s.wg)));
    vars['t_2m']!.add(_round(s.t));
    vars['d_2m']!.add(_round(math.min(s.t, s.d)));
    vars['r_100m']!.add(_round(s.r50.clamp(0, 100)));
    vars['tp']!.add(_round(math.max(0, s.tp), 2));
    vars['lpi']!.add(_round(math.max(0, s.lpi)));
    vars['ia_bld1']!.add(_round(math.max(0, s.ice), 2));
  }

  final json = {
    'note': 'FAKE, SYNTHETIC weather for UI checks only. Not a forecast and not from the '
        'organisers\' API. Made by tool/make_fake_forecast.dart; scenarios in CLAUDE.md §16.',
    'siteId': siteId,
    'synthetic': true,
    'fetchedAt': DateTime.utc(2026, 2, 2, 4).toIso8601String(),
    'start': start.millisecondsSinceEpoch,
    'stepMs': stepMinutes * 60 * 1000,
    'vars': vars,
  };
  final file = File('assets/fake_forecast.json')..writeAsStringSync(jsonEncode(json));
  stdout.writeln('Wrote ${file.path}: ${vars['tp']!.length} steps, '
      '${start.toIso8601String()} to ${end.toIso8601String()}.');
}
