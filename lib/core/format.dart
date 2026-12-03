// Time and number formatting.
//
// The organisers define everything in UTC (forecast data, scenario dates,
// working hours), and the jury compares our answers with theirs. So the app
// works in UTC and shows UTC, labelled "UTC". German local time
// (Europe/Berlin) is only shown as a small hint, via [formatLocal].

import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'i18n.dart';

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

/// [minutesOfDay] UTC on [day], e.g. day + 480 → 08:00 UTC.
DateTime siteTimeToUtc(DateTime day, int minutesOfDay) =>
    DateTime.utc(day.year, day.month, day.day).add(Duration(minutes: minutesOfDay));

/// The UTC calendar day of [utc], as a date-only value (midnight UTC).
DateTime siteDay(DateTime utc) {
  final u = utc.toUtc();
  return DateTime.utc(u.year, u.month, u.day);
}

/// Minutes since midnight UTC, e.g. 8:30 → 510.
int siteMinutes(DateTime utc) {
  final u = utc.toUtc();
  return u.hour * 60 + u.minute;
}

String _two(int value) => value.toString().padLeft(2, '0');

const List<String> _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const List<String> _weekdaysLong = [
  'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday',
];
const List<String> _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// "08:00" in UTC, without a label (for tight spaces like the timeline).
String formatClockShort(DateTime time) {
  final u = time.toUtc();
  return '${_two(u.hour)}:${_two(u.minute)}';
}

/// "08:00 UTC".
String formatClock(DateTime time) => '${formatClockShort(time)} UTC';

/// "09:00 local": German local time, shown small next to a UTC time.
String formatLocal(DateTime time) {
  final local = toSiteTime(time);
  return t('{time} local', {'time': '${_two(local.hour)}:${_two(local.minute)}'});
}

/// "08:00" for minutes since midnight.
String formatMinutes(int minutesOfDay) =>
    '${_two(minutesOfDay ~/ 60 % 24)}:${_two(minutesOfDay % 60)}';

/// "Thu 4 Dec" for a UTC instant.
String formatDay(DateTime time) => formatDate(siteDay(time));

/// "Thu 4 Dec" for a date-only value.
String formatDate(DateTime day) => _date(t(_weekdays[day.weekday - 1]), day);

/// "Thursday 4 Dec" for a date-only value.
String formatDateLong(DateTime day) => _date(t(_weekdaysLong[day.weekday - 1]), day);

/// "Thu 4 Dec" in English, "Do, 4. Dez." in German.
String _date(String weekday, DateTime day) {
  final month = t(_months[day.month - 1]);
  return appLanguage == 'de' ? '$weekday, ${day.day}. $month' : '$weekday ${day.day} $month';
}

/// "Thursday" for a date-only value.
String formatWeekday(DateTime day) => t(_weekdaysLong[day.weekday - 1]);

/// "Thu" for a date-only value.
String formatWeekdayShort(DateTime day) => t(_weekdays[day.weekday - 1]);

/// "Today", "Tomorrow" or "Thu 4 Dec", for a date-only [day].
String formatRelativeDay(DateTime day, DateTime today) {
  final diff = day.difference(today).inDays;
  if (diff == 0) return t('Today');
  if (diff == 1) return t('Tomorrow');
  return formatDate(day);
}

String formatDayTime(DateTime time) => '${formatDay(time)} ${formatClock(time)}';

/// "08:00 – 11:00 UTC", with days when the slot runs past midnight.
String formatSlot(DateTime start, DateTime end) {
  if (end.difference(start) <= const Duration(hours: 24) && siteDay(start) == siteDay(end)) {
    return '${formatClockShort(start)} – ${formatClockShort(end)} UTC';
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
