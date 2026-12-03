// The Assistant tab without any AI (keyword rules), on the team's app state:
// the tools still run and answer with the engine's own text. Needs the
// network: the weather comes from the organisers' API.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wedrigo/core/rules.dart' show Role;
import 'package:wedrigo/data/repositories.dart' show Profile;
import 'package:wedrigo/state/app_state.dart';

Profile _profile(Role role) => Profile(
      name: role == Role.manager ? 'Anna Becker' : 'Max Schulz',
      phone: '+49 151 0000 0000',
      role: role,
      managerName: 'Anna Becker',
      managerPhone: '+49 151 0000 0101',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  test('technician: a weather check by keywords', () async {
    SharedPreferences.setMockInitialValues({});
    final app = await AppState.load();
    await app.saveProfile(_profile(Role.technician));
    expect(app.assistant.usesTools, isFalse, reason: 'no AI key in tests');

    final m = await app.assistant.send('Can I do a tower inspection at Leiferde tomorrow?');
    stdout.writeln('${m.text} | ${m.trace} | ${m.result?.text}');
    expect(m.result?.text, contains('Tower'));
    expect(m.result?.check, isNotNull);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('manager: who is free, and the job list', () async {
    SharedPreferences.setMockInitialValues({});
    final app = await AppState.load();
    await app.saveProfile(_profile(Role.manager));

    var m = await app.assistant.send('Who is free tomorrow?');
    stdout.writeln(m.result?.text);
    expect(m.result?.text, contains('Technicians on'));

    m = await app.assistant.send('What jobs are planned?');
    stdout.writeln(m.result?.text);
    expect(m.result?.text, anyOf(contains('Jobs from'), contains('No jobs')));
  }, timeout: const Timeout(Duration(minutes: 2)));
}
