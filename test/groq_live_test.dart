@Tags(['live'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wedrigo/ai/assistant.dart';
import 'package:wedrigo/ai/groq_explanation.dart';
import 'package:wedrigo/core/explain.dart';
import 'package:wedrigo/state/app_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // real network

  test('ask Groq one fixed question', () async {
    expect(aiConfigured, isTrue, reason: 'Pass --dart-define=GROQ_API_KEY=...');
    const question = 'Hello, how are you?';
    final reply = await groqChat(
      system: 'Answer in plain English, in at most three sentences.',
      user: question,
    );
    stdout.writeln('Groq: $reply');
    expect(reply.trim(), isNotEmpty);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('the "Why" in plain words, for a Go, a Delay and a No-Go', () async {
    expect(aiConfigured, isTrue, reason: 'Pass --dart-define=GROQ_API_KEY=...');
    SharedPreferences.setMockInitialValues({});
    final app = await AppState.load();
    final checks = [
      ('suderdeich', 'blade_delamination_repair', DateTime.utc(2025, 10, 10), 8 * 60),
      ('suderdeich', 'blade_delamination_repair', DateTime.utc(2025, 10, 10), 10 * 60),
      ('leiferde', 'tower_inspection', DateTime.utc(2025, 1, 9), 8 * 60),
      ('natenstedt', 'blade_replacement', DateTime.utc(2025, 6, 29), 8 * 60),
    ];
    var fromAi = 0;
    for (final (siteId, taskId, day, start) in checks) {
      final r = await app.runCheck(
          site: app.siteById(siteId), task: app.rules.tasks[taskId]!, day: day, startMinutes: start);
      final why = await explainAssessment(r.assessment);
      stdout.writeln('\n${r.assessment.decision.label} · $taskId at $siteId');
      stdout.writeln('RULES: ${whyText(r.assessment)}');
      stdout.writeln('AI   : ${why.text}\n       (${why.source.label}${why.note == null ? '' : ' · ${why.note}'})');
      if (why.source == AiSource.groq) fromAi++;
    }
    expect(fromAi, greaterThan(0));
  }, timeout: const Timeout(Duration(minutes: 2)));
}
