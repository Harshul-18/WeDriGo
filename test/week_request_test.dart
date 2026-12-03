// Runs alone in its own file, like demo_flow_test: app start-up caches assets
// and preferences.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:wedrigo/core/engine.dart';
import 'package:wedrigo/data/repositories.dart';
import 'package:wedrigo/main.dart';
import 'package:wedrigo/state/app_state.dart';
import 'package:wedrigo/ui/screens/root_screen.dart';

void main() {
  testWidgets('No-Go: no yellow warning; ask the manager, who sends a job', (tester) async {
    // Scenario s6a: Leiferde, "today" Wed 8 Jan 2025.
    SharedPreferences.setMockInitialValues({
      'profile': jsonEncode(Profile.demo.toJson()),
      'site': 'leiferde',
      'demo_clock': ['2025-01-08T06:10:00.000Z', DateTime.now().toIso8601String()],
    });
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    rootBundle.clear();
    await tester.pumpWidget(const WeDriGoApp());
    for (var i = 0; i < 50 && find.byType(RootScreen).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    final app = Provider.of<AppState>(tester.element(find.byType(RootScreen)), listen: false);
    final me = app.profile!.name;

    // Tower inspection at Leiferde on Thu 9 Jan 2025 is a No-Go (bundled
    // organisers' forecast), with no yellow warning on top of it.
    app.update(() {
      app.form.siteId = 'leiferde';
      app.form.taskId = 'tower_inspection';
      app.form.day = DateTime.utc(2025, 1, 9);
    });
    final check = (await tester.runAsync(app.checkTechnicianForm))!;
    expect(check.assessment.decision, Decision.noGo);
    expect(check.warning, isNull);

    // The technician asks once; asking again does not send a second request.
    expect(await tester.runAsync(() => app.askManagerToCheckWeek(check.assessment)), isTrue);
    expect(await tester.runAsync(() => app.askManagerToCheckWeek(check.assessment)), isFalse);
    expect(app.openWeekRequests, hasLength(1));

    // The manager view has its own profile (the technician's site manager)
    // and shows the request on the Plan tab.
    await tester.runAsync(app.switchRole);
    await tester.pumpAndSettle();
    expect(app.profile!.name, isNot(me));
    expect(app.phoneTechnician, me);
    expect(find.text('$me asks you to check the week'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('check-week-request')));
      await Future<void>.delayed(const Duration(seconds: 1));
    });
    await tester.pumpAndSettle();
    expect(app.openedRequest, isNotNull);
    expect(app.form.taskId, 'tower_inspection');

    // Assigning a safe day to the technician answers the request.
    final week = (await tester.runAsync(() => app.findBestDays()))!;
    final best = week.bestDay!;
    await tester.runAsync(() => app.assign(best.assessment!, me));
    await tester.pumpAndSettle();
    expect(app.openWeekRequests, isEmpty);
    expect(find.text('$me asks you to check the week'), findsNothing);
    expect(app.myJobs, isEmpty); // the manager has no jobs of their own

    // Back to the technician: the same profile as before, with the new job.
    await tester.runAsync(app.switchRole);
    await tester.pumpAndSettle();
    expect(app.profile!.name, me);
    expect(app.myJobs.single.status, AssignedStatus.isNew);
    expect(app.myJobs.single.from, contains(app.otherProfile!.name));

    // Stop the app's 5-second ticker so the test can end.
    await tester.pumpWidget(const SizedBox());
    app.dispose();
  });
}
