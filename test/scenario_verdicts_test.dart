// The organisers' 12 scenarios through the app's own checks (bundled copy of
// their forecast), with the verdicts we expect. Each one was also worked out
// separately from the same data with a short script.
//
// Manager tasks (1–3): five days from date_ini. Technician tasks (4–6): the
// day date_ini from 08:00 UTC. Working hours 08:00–17:00 UTC.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wedrigo/core/engine.dart';
import 'package:wedrigo/core/format.dart';
import 'package:wedrigo/core/rules.dart';
import 'package:wedrigo/data/repositories.dart';
import 'package:wedrigo/state/app_state.dart';

// "go 08:00" = Go from 08:00 UTC; "delay 10:20" = later start that day.
const expected = {
  's1a': ['go 08:00', 'noGo', 'noGo', 'noGo', 'noGo'],
  's1b': ['go 08:00', 'noGo', 'noGo', 'go 08:00', 'go 08:00'],
  's2a': ['delay 08:30', 'noGo', 'noGo', 'noGo', 'noGo'],
  's2b': ['noGo', 'noGo', 'noGo', 'noGo', 'noGo'],
  's3a': ['noGo', 'go 08:00', 'go 08:00', 'noGo', 'noGo'],
  's3b': ['noGo', 'go 08:00', 'go 08:00', 'go 08:00', 'go 08:00'],
  's4a': ['go 08:00'],
  's4b': ['go 08:00'],
  's5a': ['go 08:00'],
  's5b': ['noGo'],
  's6a': ['noGo'],
  's6b': ['delay 10:20'],
};

String verdict(Assessment? a) {
  if (a == null) return 'no data';
  final slot = a.workSlot;
  return slot == null ? a.decision.name : '${a.decision.name} ${formatClockShort(slot.start)}';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the 12 scenarios give the expected verdicts', () async {
    SharedPreferences.setMockInitialValues({'profile': jsonEncode(Profile.demo.toJson())});
    final app = await AppState.load();
    expect(app.scenarios, hasLength(12));
    for (final s in app.scenarios) {
      await app.applyScenario(s);
      final task = app.rules.tasks[s.taskId]!;
      final List<String> got;
      if (task.role == Role.manager) {
        final week = await app.findBestDays();
        got = [for (final d in week.days) verdict(d.assessment)];
      } else {
        got = [verdict((await app.checkTechnicianForm()).assessment)];
      }
      expect(got, expected[s.id], reason: s.id);
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
