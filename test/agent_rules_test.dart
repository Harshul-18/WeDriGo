// The Assistant tab without any AI (keyword rules): the tools still run,
// and the agent says when a day was moved or is outside the planned week.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wedrigo/data/repositories.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wedrigo/core/rules.dart' show Role;
import 'package:wedrigo/state/app_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  test('agent tells when a day is moved', () async {
    SharedPreferences.setMockInitialValues({'profile': jsonEncode(Profile.demo.toJson())});
    final app = await AppState.load();
    expect(app.ai.available, isFalse);

    await app.setRole(Role.technician);
    var m = await app.assistant.send('Can I do a tower inspection at Leiferde tomorrow?');
    stdout.writeln(m.result?.text);
    expect(m.result?.text, contains('only has forecast data'));

    await app.setRole(Role.manager);
    m = await app.assistant.send('Sara is off on Wednesday');
    await app.assistant.confirm(m, true);
    stdout.writeln(m.result?.text);
    expect(m.result?.text, contains('outside the planned week'));
  }, timeout: const Timeout(Duration(minutes: 2)));
}
