import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/format.dart';
import '../core/rules.dart';

/// The app's "now".
///
/// The forecast is a fixed historical dataset, so the app cannot use the
/// phone's real clock. The demo clock starts at 06:10 local time on the
/// site's demo day (sites.csv) and then runs at normal speed. The demo panel
/// can move it forward, and starting a task jumps it to the task's start.
class DemoClock extends ChangeNotifier {
  static const _key = 'demo_clock';

  /// Demo time at the moment [_realAnchor] was taken.
  DateTime _base = DateTime.now().toUtc();
  DateTime _realAnchor = DateTime.now();

  DateTime get now => _base.add(DateTime.now().difference(_realAnchor));

  /// The local calendar day of [now], as a date-only value.
  DateTime get today => siteDay(now);

  /// 06:10 local time on the site's demo day (or the real today).
  static DateTime startFor(Site site) =>
      siteTimeToUtc(site.demoDay ?? siteDay(DateTime.now()), 6 * 60 + 10);

  void jumpTo(DateTime time) {
    _base = time.toUtc();
    _realAnchor = DateTime.now();
    _save();
    notifyListeners();
  }

  void advance(Duration d) => jumpTo(now.add(d));

  void resetFor(Site site) => jumpTo(startFor(site));

  /// Loads the saved clock, or starts it for [site].
  Future<void> load(Site site) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(_key);
    if (saved == null || saved.length != 2) {
      resetFor(site);
      return;
    }
    _base = DateTime.parse(saved[0]).toUtc();
    _realAnchor = DateTime.parse(saved[1]);
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key, [_base.toIso8601String(), _realAnchor.toIso8601String()]);
  }
}
