import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wedrigo/ai/groq_explanation.dart';

void main() {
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
}
