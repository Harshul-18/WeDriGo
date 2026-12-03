import 'package:flutter_test/flutter_test.dart';

import 'package:wedrigo/ai/assistant.dart' show AiLanguage;
import 'package:wedrigo/core/format.dart';
import 'package:wedrigo/l10n/tr.dart';
import 'package:wedrigo/l10n/translations.dart';

void main() {
  tearDown(() => currentLanguage = AiLanguage.english);

  test('every translation keeps the placeholders of its English text', () {
    final placeholder = RegExp(r'\{\d+\}');
    Set<String> of(String s) => {for (final m in placeholder.allMatches(s)) m.group(0)!};
    for (final e in translations.entries) {
      expect(e.value, hasLength(3), reason: e.key);
      for (final t in e.value) {
        expect(of(t), of(e.key), reason: '${e.key} -> $t');
      }
    }
  });

  test('switching the language changes texts and day names', () {
    final thu = DateTime.utc(2026, 12, 3);
    expect(tr('Start later'), 'Start later');
    expect(formatDate(thu), 'Thu 3 Dec');
    currentLanguage = AiLanguage.german;
    expect(tr('Start later'), 'Später starten');
    expect(trf('Be down by {0}', ['13:30']), 'Bis 13:30 unten sein');
    expect(formatDate(thu), 'Do 3 Dez');
    currentLanguage = AiLanguage.danish;
    expect(tr('Today'), 'I dag');
    expect(tr('No text with this key'), 'No text with this key');
  });
}
