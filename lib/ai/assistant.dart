import 'dart:convert';

import '../core/engine.dart';
import '../core/explain.dart';
import '../core/format.dart';
import 'groq_explanation.dart';

enum AiSource {
  groq,
  rules;

  String get label => switch (this) {
        AiSource.groq => 'In plain words by AI (online) · checked against the forecast',
        AiSource.rules => 'Written on this phone from the forecast (no AI)',
      };
}

/// Languages the AI can write explanations and answers in. The app itself
/// stays in English; rule-based text is always English.
enum AiLanguage {
  english('English'),
  german('Deutsch'),
  spanish('Español'),
  danish('Dansk');

  final String label;
  const AiLanguage(this.label);

  String get englishName => switch (this) {
        AiLanguage.english => 'English',
        AiLanguage.german => 'German',
        AiLanguage.spanish => 'Spanish',
        AiLanguage.danish => 'Danish',
      };
}

class AiText {
  final String text;
  final AiSource source;

  /// Set when the AI reply was rejected and this is the fallback.
  final String? note;

  const AiText(this.text, this.source, {this.note});
}

String _languageRule(AiLanguage language) => language == AiLanguage.english
    ? 'Write in plain English.'
    : 'Write in ${language.englishName}. Keep the decision words Go, Delay and No-Go '
        'in English exactly as written, and keep every time as written.';

String _explainSystem(AiLanguage language) =>
    'You explain a wind-farm weather check to a field worker with no weather training. '
    'Use everyday words: say "wind gusts too strong" instead of "gusts at 100 m: 12.3 m/s", '
    'and leave out numbers that are not needed. '
    'Use only the facts in the JSON. Say the decision exactly as given: Go, Delay, or No-Go. '
    'Then say why in plain words and what to do next. '
    'Do not invent times, values or hazards. Keep times in UTC as written. '
    'At most two short sentences. Do not say the work is authorised; '
    'the site supervisor gives final authorisation. ${_languageRule(language)}';

String _askSystem(AiLanguage language) =>
    'You answer a wind-farm technician or site manager about a planned task. '
    'Use only the facts in the JSON, including same_task_by_day for other days. '
    'If the facts do not answer the question, say so. '
    'Use the words Go, Delay and No-Go only for the decision in the JSON; '
    'for other days say "suitable" or "no window". '
    'Never turn a No-Go or Delay into a Go. Keep times in UTC as written. '
    'At most three short sentences. The site supervisor gives final authorisation. '
    '${_languageRule(language)}';

String _translateSystem(AiLanguage language) =>
    'Translate the text into ${language.englishName} for a wind-farm field worker. '
    'Translate only; add nothing and leave nothing out. Keep the words Go, Delay and No-Go '
    'in English, and keep every time, date and number exactly as written. '
    'Reply with the translation only.';

final RegExp _noGoWord = RegExp(r'\bno[- ]?go\b');
final RegExp _delayWord = RegExp(r'\bdelay');
final RegExp _goWord = RegExp(r'(?<!no[- ])\bgo\b');
final RegExp _clockTime = RegExp(r'\b\d{1,2}:\d{2}\b');

/// True when [text] states [decision] and no other decision.
bool keepsDecision(String text, Decision decision) {
  final lower = text.toLowerCase();
  final noGo = _noGoWord.hasMatch(lower);
  final delay = _delayWord.hasMatch(lower);
  final go = _goWord.hasMatch(lower);
  return switch (decision) {
    Decision.go => go && !noGo && !delay,
    Decision.delay => delay && !noGo,
    Decision.noGo => noGo,
  };
}

/// The decision words (go, delay, no-go) that [text] uses.
Set<Decision> decisionWords(String text) {
  final lower = text.toLowerCase();
  return {
    if (_goWord.hasMatch(lower)) Decision.go,
    if (_delayWord.hasMatch(lower)) Decision.delay,
    if (_noGoWord.hasMatch(lower)) Decision.noGo,
  };
}

String _normaliseClock(String t) => t.length == 4 ? '0$t' : t;

/// Clock times like "08:00" in [text].
List<String> clockTimes(String text) =>
    [for (final m in _clockTime.allMatches(text)) _normaliseClock(m.group(0)!)];

const Map<String, String> _weekdayWords = {
  'monday': 'Mon', 'tuesday': 'Tue', 'wednesday': 'Wed', 'thursday': 'Thu',
  'friday': 'Fri', 'saturday': 'Sat', 'sunday': 'Sun',
  'mon': 'Mon', 'tue': 'Tue', 'tues': 'Tue', 'wed': 'Wed', 'thu': 'Thu',
  'thur': 'Thu', 'thurs': 'Thu', 'fri': 'Fri',
};

/// Weekdays named in [text], as "Mon".."Sun".
Set<String> weekdaysIn(String text) => {
      for (final m in RegExp(r'\b[a-z]+\b').allMatches(text.toLowerCase()))
        ?_weekdayWords[m.group(0)],
    };

/// True when every clock time and weekday in [reply] also appears in [facts].
///
/// Catches a model that invents a time or a day the forecast never gave.
bool isGrounded(String reply, String facts) {
  final known = clockTimes(facts).toSet();
  if (!clockTimes(reply).every(known.contains)) return false;
  final factDays = {
    for (final m in RegExp(r'\b(Mon|Tue|Wed|Thu|Fri|Sat|Sun)\b').allMatches(facts)) m.group(0)!,
  };
  return weekdaysIn(reply).every(factDays.contains);
}

/// True when [translation] keeps every time and decision word of [source].
bool keepsFacts(String source, String translation) {
  final a = clockTimes(source)..sort();
  final b = clockTimes(translation)..sort();
  final before = decisionWords(source), after = decisionWords(translation);
  return a.join(',') == b.join(',') && before.length == after.length && before.containsAll(after);
}

Future<AiText> _translate(String text, AiLanguage language) async {
  final fallback = AiText(text, AiSource.rules);
  if (language == AiLanguage.english || !aiConfigured) return fallback;
  try {
    final reply = (await groqChat(system: _translateSystem(language), user: text)).trim();
    if (keepsFacts(text, reply)) return AiText(reply, AiSource.groq);
    return AiText(text, AiSource.rules,
        note: 'The translation changed a time or decision, so the English text is shown.');
  } catch (_) {
    return fallback;
  }
}

/// [text] in [language], translated by the AI. Returns the English text
/// when the AI is not connected or the translation changed a time or a
/// decision word.
Future<AiText> translateText(String text, AiLanguage language) => _translate(text, language);

/// AI rewrite of the rule-based reason. Falls back to the rule text when
/// the AI is unavailable, the reply states a different decision, or it
/// names a time or day that is not in the facts.
Future<AiText> explainAssessment(
  Assessment a, {
  Duration? climbDown,
  AiLanguage language = AiLanguage.english,
}) async {
  final fallback = AiText(whyText(a), AiSource.rules);
  if (!aiConfigured) return fallback;
  try {
    final facts = jsonEncode(assessmentFacts(a, climbDown: climbDown));
    final reply = await groqChat(system: _explainSystem(language), user: facts);
    final text = reply.trim();
    if (keepsDecision(text, a.decision) && isGrounded(text, facts)) {
      return AiText(text, AiSource.groq);
    }
    return AiText(fallback.text, AiSource.rules,
        note: 'The AI reply did not match the forecast check, so the rule-based text is shown.');
  } catch (_) {
    return fallback;
  }
}

const List<String> _monthWords = [
  'jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec',
];

/// The day in [outlook] that [question] names, or null when it names none.
///
/// Understands "today" and "tomorrow" (relative to the planned day),
/// weekday names, and dates like "16 Jan" or "Jan 16".
DayOutlook? askedDay(String question, List<DayOutlook> outlook) {
  if (outlook.isEmpty) return null;
  final q = question.toLowerCase();
  if (RegExp(r'\btomorrow\b').hasMatch(q)) return outlook.length > 1 ? outlook[1] : null;
  if (RegExp(r'\btoday\b').hasMatch(q)) return outlook.first;

  final month = _monthWords.join('|');
  final date = RegExp('\\b(\\d{1,2})(?:st|nd|rd|th)?\\s+($month)[a-z]*\\b|\\b($month)[a-z]*\\s+(\\d{1,2})\\b')
      .firstMatch(q);
  if (date != null) {
    final dayNumber = int.parse(date.group(1) ?? date.group(4)!);
    final monthNumber = _monthWords.indexOf(date.group(2) ?? date.group(3)!) + 1;
    for (final d in outlook) {
      if (d.day.day == dayNumber && d.day.month == monthNumber) return d;
    }
    return DayOutlook(DateTime.utc(outlook.first.day.year, monthNumber, dayNumber),
        outlook.first.plannedStart, null, outside: true);
  }

  final weekdays = weekdaysIn(q);
  if (weekdays.isEmpty) return null;
  // The day the task would move to: the last weekday named ("from Tue to Wed").
  final names = [
    for (final m in RegExp(r'\b[a-z]+\b').allMatches(q))
      ?_weekdayWords[m.group(0)],
  ];
  for (final d in outlook) {
    if (formatDay(d.day).startsWith(names.last)) return d;
  }
  return null;
}

final RegExp _earliestQuestion = RegExp(
  r'\b(earliest|soonest|next|first)\b.*\b(window|slot|time|day|chance)\b|\bwhen can\b|\bwhen is\b',
);

/// A computed answer to "can I move it to Thursday?" or "what is the
/// earliest window?", built only from [outlook]. Null for other questions.
/// Times are the site's local time, like everywhere else in the app.
String? whatIfAnswer(String question, Assessment a, List<DayOutlook> outlook) {
  if (outlook.isEmpty) return null;
  final need = '${describeNeed(a)} continuous window';
  final from = formatClock(outlook.first.plannedStart);
  final span = '${formatDay(outlook.first.day)} to ${formatDay(outlook.last.day)}';
  final day = askedDay(question, outlook);

  if (day != null) {
    if (day.outside) {
      return 'Only $span is assessed for ${a.task.label.toLowerCase()}, '
          'so ${formatDay(day.day)} cannot be checked here.';
    }
    final slot = day.earliest;
    if (slot == null) {
      return 'No. On ${formatDay(day.day)} there is no $need for '
          '${a.task.label.toLowerCase()} between $from and midnight.';
    }
    if (day.plannedTimeSuitable) {
      return 'Yes. On ${formatDay(day.day)} the $need fits from $from, '
          'the planned start time: ${formatSlot(slot.start, slot.end)}. '
          'The site supervisor gives the final authorisation.';
    }
    return 'Not at $from. On ${formatDay(day.day)} the first $need is '
        '${formatSlot(slot.start, slot.end)}. The site supervisor gives the final authorisation.';
  }

  if (_earliestQuestion.hasMatch(question.toLowerCase())) {
    for (final d in outlook) {
      final slot = d.earliest;
      if (slot != null) {
        return 'The earliest $need for ${a.task.label.toLowerCase()} '
            'from $from is ${formatDay(d.day)}, ${formatSlot(slot.start, slot.end)}.';
      }
    }
    return 'There is no $need for ${a.task.label.toLowerCase()} on any day from $span.';
  }
  return null;
}

String _outlookAnswer(String lead, List<DayOutlook>? outlook) {
  if (outlook == null || outlook.isEmpty) {
    return '$lead No forecast for the coming days is saved on this phone.';
  }
  return '$lead Saved forecast for the same task: '
      '${outlook.map(describeDayOutlook).join('; ')}.';
}

const String _unreachable = 'This question needs the AI assistant, which is not reachable.';

/// Answers a free-text question about the plan.
///
/// Day and earliest-window questions are answered from the computed
/// outlook, never by the model; the model only translates them. Other
/// questions go to the model, and its reply is dropped when it names a
/// time or day the facts do not contain, or calls a non-Go plan a Go.
Future<AiText> answerQuestion(
  String question,
  Assessment a, {
  List<DayOutlook>? outlook,
  Duration? climbDown,
  AiLanguage language = AiLanguage.english,
}) async {
  if (outlook != null) {
    final computed = whatIfAnswer(question, a, outlook);
    if (computed != null) return _translate(computed, language);
  }
  if (!aiConfigured) return AiText(_outlookAnswer(_unreachable, outlook), AiSource.rules);
  try {
    final facts = jsonEncode(assessmentFacts(a, climbDown: climbDown, outlook: outlook));
    final reply = (await groqChat(
      system: _askSystem(language),
      user: 'Facts: $facts\nQuestion: $question',
    ))
        .trim();
    final claimsGo = decisionWords(reply).contains(Decision.go);
    if (isGrounded(reply, facts) && (a.decision == Decision.go || !claimsGo)) {
      return AiText(reply, AiSource.groq);
    }
    return AiText(_outlookAnswer('The AI answer could not be checked.', outlook), AiSource.rules,
        note: 'The AI answer named a time, day or decision that is not in the forecast check, '
            'so it is not shown.');
  } catch (_) {
    return AiText(_outlookAnswer(_unreachable, outlook), AiSource.rules);
  }
}
