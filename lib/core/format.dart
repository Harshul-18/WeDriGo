// Time and number formatting.
//
// The forecast API works in UTC. Every time the user sees is the site's local
// time. All sites are in Germany, so that is Europe/Berlin, with summer and
// winter time handled by the `timezone` package.

import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

const String siteTimeZone = 'Europe/Berlin';

tz.Location? _location;

/// The site's time zone, loaded on first use.
tz.Location get siteLocation {
  if (_location == null) {
    tzdata.initializeTimeZones();
    _location = tz.getLocation(siteTimeZone);
  }
  return _location!;
}

/// [utc] as a local wall-clock time at the site.
tz.TZDateTime toSiteTime(DateTime utc) => tz.TZDateTime.from(utc.toUtc(), siteLocation);

/// The UTC instant of a local wall-clock time at the site.
DateTime siteTimeToUtc(DateTime day, int minutesOfDay) => tz.TZDateTime(
      siteLocation,
      day.year,
      day.month,
      day.day,
      minutesOfDay ~/ 60,
      minutesOfDay % 60,
    ).toUtc();

/// The local calendar day of [utc], as a date-only value (midnight UTC).
DateTime siteDay(DateTime utc) {
  final local = toSiteTime(utc);
  return DateTime.utc(local.year, local.month, local.day);
}

/// Minutes since local midnight, e.g. 8:30 → 510.
int siteMinutes(DateTime utc) {
  final local = toSiteTime(utc);
  return local.hour * 60 + local.minute;
}

String _two(int value) => value.toString().padLeft(2, '0');

const List<String> _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const List<String> _weekdaysLong = [
  'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday',
];
const List<String> _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// "08:00" in local time.
String formatClock(DateTime time) {
  final local = toSiteTime(time);
  return '${_two(local.hour)}:${_two(local.minute)}';
}

/// "08:00" for minutes since midnight.
String formatMinutes(int minutesOfDay) =>
    '${_two(minutesOfDay ~/ 60 % 24)}:${_two(minutesOfDay % 60)}';

/// "Thu 4 Dec" for a UTC instant, in local time.
String formatDay(DateTime time) => formatDate(siteDay(time));

/// "Thu 4 Dec" for a date-only value.
String formatDate(DateTime day) =>
    '${_weekdays[day.weekday - 1]} ${day.day} ${_months[day.month - 1]}';

/// "Thursday 4 Dec" for a date-only value.
String formatDateLong(DateTime day) =>
    '${_weekdaysLong[day.weekday - 1]} ${day.day} ${_months[day.month - 1]}';

/// "Thursday" for a date-only value.
String formatWeekday(DateTime day) => _weekdaysLong[day.weekday - 1];

/// "Thu" for a date-only value.
String formatWeekdayShort(DateTime day) => _weekdays[day.weekday - 1];

/// "Today", "Tomorrow" or "Thu 4 Dec", for a date-only [day].
String formatRelativeDay(DateTime day, DateTime today) {
  final diff = day.difference(today).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Tomorrow';
  return formatDate(day);
}

String formatDayTime(DateTime time) => '${formatDay(time)} ${formatClock(time)}';

/// "08:00 – 11:00", with days when the slot runs past the next midnight.
String formatSlot(DateTime start, DateTime end) {
  if (end.difference(start) <= const Duration(hours: 24) && siteDay(start) == siteDay(end)) {
    return '${formatClock(start)} – ${formatClock(end)}';
  }
  return '${formatDayTime(start)} – ${formatDayTime(end)}';
}

String formatDuration(Duration duration) {
  final hours = duration.inHours;
  final minutes = duration.inMinutes % 60;
  if (hours == 0) return '$minutes min';
  if (minutes == 0) return '$hours h';
  return '$hours h $minutes min';
}

String formatNumber(double value) {
  if (value == value.roundToDouble()) return value.toStringAsFixed(0);
  var text = value.toStringAsFixed(2);
  while (text.endsWith('0')) {
    text = text.substring(0, text.length - 1);
  }
  return text;
}
