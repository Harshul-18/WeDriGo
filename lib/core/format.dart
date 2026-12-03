// Time and number formatting.
//
// The forecast API works in UTC. Every time the user sees is the site's local
// time. All sites are in Germany, so that is Europe/Berlin, with summer and
// winter time handled by the `timezone` package.

import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import '../l10n/tr.dart';
import '../ai/assistant.dart' show AiLanguage;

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

/// Day and month names per language: English, German, Spanish, Danish.
const _weekdayNames = {
  AiLanguage.english: ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'],
  AiLanguage.german: ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'],
  AiLanguage.spanish: ['Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb', 'Dom'],
  AiLanguage.danish: ['Man', 'Tir', 'Ons', 'Tor', 'Fre', 'Lør', 'Søn'],
};
const _weekdayNamesLong = {
  AiLanguage.english: ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'],
  AiLanguage.german: ['Montag', 'Dienstag', 'Mittwoch', 'Donnerstag', 'Freitag', 'Samstag', 'Sonntag'],
  AiLanguage.spanish: ['Lunes', 'Martes', 'Miércoles', 'Jueves', 'Viernes', 'Sábado', 'Domingo'],
  AiLanguage.danish: ['Mandag', 'Tirsdag', 'Onsdag', 'Torsdag', 'Fredag', 'Lørdag', 'Søndag'],
};
const _monthNames = {
  AiLanguage.english: ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'],
  AiLanguage.german: ['Jan', 'Feb', 'Mär', 'Apr', 'Mai', 'Jun', 'Jul', 'Aug', 'Sep', 'Okt', 'Nov', 'Dez'],
  AiLanguage.spanish: ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'],
  AiLanguage.danish: ['jan', 'feb', 'mar', 'apr', 'maj', 'jun', 'jul', 'aug', 'sep', 'okt', 'nov', 'dec'],
};
List<String> get _weekdays => _weekdayNames[currentLanguage]!;
List<String> get _weekdaysLong => _weekdayNamesLong[currentLanguage]!;
List<String> get _months => _monthNames[currentLanguage]!;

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
  if (diff == 0) return tr('Today');
  if (diff == 1) return tr('Tomorrow');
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
  if (hours == 0) return trf('{0} min', [minutes]);
  if (minutes == 0) return trf('{0} h', [hours]);
  return trf('{0} h {1} min', [hours, minutes]);
}

String formatNumber(double value) {
  if (value == value.roundToDouble()) return value.toStringAsFixed(0);
  var text = value.toStringAsFixed(2);
  while (text.endsWith('0')) {
    text = text.substring(0, text.length - 1);
  }
  return text;
}
