// The photo features of the Assistant, on Groq, on this computer.
// The real agent, tools, engine and planner run; only the model is on Groq.
//
// tool/photo_demo.sh   (asks for the key, hidden)
// Photos: --dart-define=DAMAGE=… SKY=… BOOKING=… AFTER=… (jpg paths)
@Tags(['live'])
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wedrigo/core/rules.dart' show Role;
import 'package:wedrigo/data/repositories.dart' show Profile;
import 'package:wedrigo/state/app_state.dart';

const damage = String.fromEnvironment('DAMAGE');
const sky = String.fromEnvironment('SKY');
const booking = String.fromEnvironment('BOOKING');
const after = String.fromEnvironment('AFTER');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // real network: Groq and the weather service

  test('photo features on Groq', () async {
    SharedPreferences.setMockInitialValues({});
    final app = await AppState.load();
    expect(app.ai.available, isTrue, reason: 'Pass --dart-define=GROQ_API_KEY');
    // Sara reports to Anna; "switch role" then makes this phone Anna's.
    await app.saveProfile(const Profile(
        name: 'Sara Klein', phone: '+49 151 0000 0202', role: Role.technician,
        managerName: 'Anna Becker', managerPhone: '+49 151 0000 0101'));
    app.clock.jumpTo(DateTime.utc(2025, 10, 10, 8, 30)); // a working morning at Suderdeich
    final misses = <String>[];

    Future<void> ask(String text, String want, String photo) async {
      final m = await app.assistant.send(text, image: await File(photo).readAsBytes());
      final used = m.trace.isEmpty ? '' : m.trace.first.replaceFirst('AI: ', '');
      stdout.writeln('\nYOU: $text [photo ${photo.split('/').last}]\nAI : ${m.text}\n   trace: ${m.trace.join(' | ')}');
      if (used != want) misses.add('"$text" → $used (want $want)');
      if (m.action != null) {
        stdout.writeln('   confirm card: ${m.action!.summary}  → Confirm');
        await app.assistant.confirm(m, true);
      }
      if (m.result != null) stdout.writeln('   result: ${m.result!.text.replaceAll('\n', '\n           ')}');
    }

    stdout.writeln('===== TECHNICIAN =====');
    await app.setRole(Role.technician);
    app.assistant.clear();
    await ask('found this on blade 2 at suderdeich', 'report_damage', damage);
    app.assistant.clear();
    await ask('about to go up for the blade repair at suderdeich, this is what it looks like outside', 'check_sky', sky);

    stdout.writeln('\n===== MANAGER =====');
    await app.setRole(Role.manager);
    stdout.writeln('Now on this phone: ${app.profile!.name} (${app.role.name})');
    stdout.writeln('Assistant tab badge: ${app.newDamageReportCount} new report(s)');
    for (final r in app.myDamageReports) {
      stdout.writeln('  report: ${r.summary} · ${r.technician} · ${r.siteLabel} · photo: ${r.photo != null}');
    }
    for (final j in app.weekJobs) {
      stdout.writeln('  Jobs this week: ${j.task.name} at ${j.site.label} · ${j.note}');
    }
    if (app.weekJobs.isEmpty) misses.add('no draft job in Jobs this week');
    app.setWeekFrom(DateTime.utc(2025, 10, 10));
    final plan = await app.makeSchedule();
    for (final p in plan.placed) {
      stdout.writeln('  planned: ${p.job.task.name} on ${p.day.toIso8601String().substring(0, 10)} '
          '${p.slot.start.toIso8601String().substring(11, 16)}–${p.slot.end.toIso8601String().substring(11, 16)} UTC, ${p.technician}');
    }
    for (final u in plan.unplaced) {
      stdout.writeln('  not planned: ${u.job.task.name}: ${u.reason}');
    }
    app.assistant.clear();
    await ask('the repair team says this is done, is it?', 'repair_check', after);
    app.assistant.clear();
    await ask('crane booking just came in', 'check_booking', booking);

    stdout.writeln('\n===== ${misses.isEmpty ? 'ALL PICKS RIGHT' : '${misses.length} MISSES'} =====');
    for (final m in misses) {
      stdout.writeln('- $m');
    }
    stdout.writeln('Tokens: ${app.ai.tokensIn} in, ${app.ai.tokensOut} out');
  }, timeout: const Timeout(Duration(minutes: 6)));
}
