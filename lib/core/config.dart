// Fixed values from the organisers' challenge details. Change them here only.
//
// Open questions (our assumptions until the organisers answer):
// 1. Is date_end in scenarios.csv inclusive or exclusive?
//    We assume exclusive: see [dateEndExclusive].
// 2. Does "tp < x mm/h" mean the 1-hour sum of the 10-minute tp (our
//    assumption, `tp_1h` in weather.dart) or the 10-minute value x 6?
// 3. Is ia_bld1 exactly 0 when there is no icing? The API data we fetched
//    has exact zeros (smallest other value 0.01), so "<= 0" works.
// 4. Must a window fit fully inside 08:00-17:00 UTC? We assume yes: every
//    check is clipped to the working hours of one day.
// 5. What is the scale of lpi? The API returns 0-100 (values like 20, 60),
//    so it is already in percent and is used as it comes.

/// Working hours, every day (Monday to Sunday), in minutes after midnight UTC.
const int workStartMinutes = 8 * 60; // 08:00 UTC
const int workEndMinutes = 17 * 60; // 17:00 UTC

/// "08:00–17:00 UTC", for footers.
const String workingHoursText = '08:00–17:00 UTC';

/// True: a scenario's date_end is the first day NOT assessed (open question 1).
/// Flip to false if the organisers say date_end is included.
const bool dateEndExclusive = true;

/// The manager's "Look ahead" options, in days. The longest is the default.
const List<int> lookAheadOptions = [1, 3, 5];

/// Week planner: how many days it plans, and the travel time a technician needs
/// between two jobs at different sites.
const int plannerDays = 5;
const Duration travelBetweenSites = Duration(minutes: 30);

/// Week planner order: 1 critical, 2 high, 3 medium. Unknown tasks are 3.
const Map<String, int> taskPriority = {
  'blade_replacement': 1,
  'major_corrective_maintenance': 2,
  'blade_delamination_repair': 2,
  'crane_operation': 3,
  'tower_inspection': 3,
};

/// The daily authorisation task: shown as a banner, never given to a technician.
const String siteAccessTaskId = 'site_access';

/// The week the demo's "Seed week jobs" plans: the bundled forecast has all
/// four sites for this week (tool/fetch_demo_forecast.py).
final DateTime plannerDemoWeek = DateTime.utc(2025, 3, 24);

// ------------------------------------------------- API cost estimate
// What the on-device AI would cost on a cloud API. Prices in US$ per
// 1 million tokens (input, output): Anthropic list prices, Nov 2026.
// Change them here when prices change.
const Map<String, (double, double)> apiPrices = {
  'Claude Haiku 5.5': (0.10, 0.50),
  'Claude Sonnet 5.5': (2.00, 10.00),
  'Claude Opus 5.5': (4.00, 20.00),
};

/// Input tokens one photo costs on Claude: about width × height / 750,
/// so ~1,400 for our photos (at most 1024 × 1024).
const int apiTokensPerPhoto = 1400;
