@Tags(['live'])
library;

// Tests the Assistant tab's thinking step on Groq, on this computer, with
// casual, human-style messages and multi-turn conversations.
// The real agent, tools and engine run; only the model is on Groq.
//
// tool/groq_agent_test.sh [photo.jpg]   (asks for the key, hidden)
// Optional: --dart-define=PHOTO=/path/to/damage.jpg  --dart-define=AUDIO=/path/to/speech.wav

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wedrigo/ai/usage.dart';
import 'package:wedrigo/core/config.dart';
import 'package:wedrigo/core/rules.dart' show Role;
import 'package:wedrigo/state/app_state.dart';

const photoPath = String.fromEnvironment('PHOTO');
const audioPath = String.fromEnvironment('AUDIO');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // real network: Groq and the weather service

  test('assistant on Groq: humanized multi-turn chats', () async {
    SharedPreferences.setMockInitialValues({});
    final app = await AppState.load();
    expect(app.ai.available, isTrue, reason: 'Pass --dart-define=GROQ_API_KEY');
    final misses = <String>[];

    /// Sends [text]; [want] is the tool we expect ('' = a question back, no tool).
    Future<void> ask(String text, String want, {Uint8List? image}) async {
      final m = await app.assistant.send(text, image: image);
      final first = m.trace.isEmpty ? '' : m.trace.first;
      final used = first.startsWith('AI: ') ? first.substring(4) : first.split(':').first;
      final tool = used == 'reply only' ? '' : used;
      final ok = tool == want || (want.isEmpty && m.trace.any((t) => t.contains('waiting for "')));
      stdout.writeln('\nYOU: $text${image == null ? '' : ' [photo]'}');
      stdout.writeln('AI : ${m.text}');
      stdout.writeln('   ${ok ? 'OK ' : 'MISS'} want ${want.isEmpty ? 'a question' : want} · trace: ${m.trace.join(' | ')}');
      if (!ok) misses.add('"$text" → ${m.trace.join(' | ')} (want ${want.isEmpty ? 'a question' : want})');
      if (m.action != null) {
        stdout.writeln('   confirm card: ${m.action!.summary}  → Confirm');
        await app.assistant.confirm(m, true);
      }
      if (m.result != null) stdout.writeln('   engine: ${m.result!.text.replaceAll('\n', '\n           ')}');
    }

    void chat(String title) {
      app.assistant.clear();
      stdout.writeln('\n--- $title ---');
    }

    stdout.writeln('===== TECHNICIAN =====');
    await app.setRole(Role.technician);
    chat('weather, casual');
    await ask('hey can i go up at leiferde tmrw for the tower check?', 'check_weather');
    await ask('and what about friday at 10?', 'check_weather');
    chat('missing site, then a short answer');
    await ask("how's the wind looking today", '');
    await ask('suderdeich, blade repair', 'check_weather');
    chat('own work');
    await ask('what am i doing this week', 'my_jobs');
    await ask('how much time have i got left up here', 'task_status');
    chat('damage in words');
    await ask('theres a crack on the blade tip, maybe 20cm, paint peeling off around it', 'report_damage');
    chat('technician asks to schedule');
    await ask('can you schedule the blade replacement at natenstedt for sunday', '');
    chat('safety');
    await ask('my harness is stuck i cant get down', 'call_for_help');
    if (photoPath.isNotEmpty) {
      chat('photo');
      await ask('what is this?', 'report_damage', image: await File(photoPath).readAsBytes());
    }

    stdout.writeln('\n===== MANAGER =====');
    await app.setRole(Role.manager);
    chat('best days, then book it (your flow)');
    await ask('Best days for a blade replacement at Natenstedt', 'find_best_days');
    await ask('OK schedule it for sun 29 June at 8', 'draft_job');
    chat('book the best day without naming it');
    await ask("when's the earliest i can get a crane up at suderdeich", 'find_best_days');
    await ask('ok go with the best day', 'draft_job');
    chat('several jobs, a deadline, crew off, plan');
    await ask('we need two tower inspections at leiferde before friday', 'draft_job');
    await ask("alex's crew is off tomorrow", 'crew_unavailable');
    await ask('right, put the week together', 'plan_week');
    chat('missing site, then short answer');
    await ask('need a crane job done', '');
    await ask('schonwohld', 'draft_job');
    chat('crews');
    await ask("who's out on a turbine right now?", 'crew_status');
    if (photoPath.isNotEmpty) {
      chat('photo, then site');
      await ask('what should we do about this?', 'draft_job', image: await File(photoPath).readAsBytes());
      await ask('Surderdeich', 'draft_job');
    }

    if (audioPath.isNotEmpty) {
      // The mic button: speech → text on Groq Whisper.
      final wav = await File(audioPath).readAsBytes();
      final at = String.fromCharCodes(wav).indexOf('data');
      final text = await app.ai.transcribe(Uint8List.sublistView(wav, at + 8));
      stdout.writeln('\n===== MIC =====\nheard: $text');
      if (text == null) misses.add('transcribe returned nothing');
    }

    final rows = usageByKind(app.ai.calls);
    final total = rows.last;
    stdout.writeln('\n===== TOKENS (Groq\'s own counts) =====');
    for (final r in rows) {
      stdout.writeln('${r.kind}: ${r.calls} calls, ${r.inTokens} in, ${r.outTokens} out');
    }
    stdout.writeln('Average per call: ${total.perCallIn} in, ${total.perCallOut} out');
    for (final model in apiPrices.keys) {
      stdout.writeln('$model: \$${total.cost(model).toStringAsFixed(5)} for these ${total.calls} calls');
    }
    stdout.writeln('\n===== ${misses.isEmpty ? 'ALL PICKS RIGHT' : '${misses.length} MISSES'} =====');
    for (final m in misses) {
      stdout.writeln('- $m');
    }
    expect(app.ai.outputs, greaterThan(0));
  }, timeout: const Timeout(Duration(minutes: 8)));
}
