// The app's languages: English (source), German, Spanish and Danish.
//
// Every visible string is written in English in the code and wrapped:
//   tr('Start task')                      plain text
//   trf('Be down by {0}', [clock])        text with values; {0}, {1}, …
// The English text is the key into [translations]. A missing entry falls
// back to English, so nothing ever shows blank.

import '../ai/assistant.dart' show AiLanguage;
import 'translations.dart';

/// The language shown now. Set by [AppState.setLanguage] at start-up and
/// when the person picks another one; core code (texts, SMS) reads it too.
AiLanguage currentLanguage = AiLanguage.english;

int get _column => switch (currentLanguage) {
  AiLanguage.english => -1,
  AiLanguage.german => 0,
  AiLanguage.spanish => 1,
  AiLanguage.danish => 2,
};

/// [english] in the current language.
String tr(String english) {
  final i = _column;
  if (i < 0) return english;
  final row = translations[english];
  return row == null ? english : row[i];
}

/// [template] in the current language, with {0}, {1}, … replaced by [args].
String trf(String template, List<Object?> args) {
  var s = tr(template);
  for (var i = 0; i < args.length; i++) {
    s = s.replaceAll('{$i}', '${args[i]}');
  }
  return s;
}

/// [text] as used inside a sentence: lowercase, except in German, where
/// nouns keep their capital ("Windböen", not "windböen").
String inSentence(String text) =>
    currentLanguage == AiLanguage.german ? text : text.toLowerCase();
