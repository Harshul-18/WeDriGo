// Runs alone in its own file: the app's start-up caches assets and
// preferences, which cannot be shared between two widget tests that both
// start the app.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:wedrigo/core/format.dart';
import 'package:wedrigo/data/control_room.dart';
import 'package:wedrigo/data/repositories.dart';
import 'package:wedrigo/main.dart';
import 'package:wedrigo/state/app_state.dart';
import 'package:wedrigo/ui/screens/root_screen.dart';

void main() {
  testWidgets('offline demo: check, start task, forecast update by SMS', (tester) async {
    SharedPreferences.setMockInitialValues({'profile': jsonEncode(Profile.demo.toJson())});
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

    // The API is off in tests: the fake test site's "tomorrow" (Tue 3 Feb
    // 2026) is calm, so blade delamination repair at 08:00 is a Go.
    await tester.tap(find.byKey(const ValueKey('task-dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Blade delamination repair').last);
    await tester.pumpAndSettle();
    // Technicians never work alone: the manager has paired this phone's
    // technician with a colleague for the slot that is checked.
    final start = siteTimeToUtc(app.form.day, app.form.startMinutes);
    await tester.runAsync(
      () => app.restoreJobs([
        for (final (i, name) in [app.phoneTechnician, 'Max Schulz'].indexed)
          AssignedJob(
            id: 'pair-$i',
            teamId: 'pair',
            assignee: name,
            siteId: app.form.siteId,
            siteLabel: app.siteById(app.form.siteId).label,
            taskId: 'blade_delamination_repair',
            taskLabel: 'Blade delamination repair',
            start: start,
            end: start.add(const Duration(hours: 3)),
            from: 'Site manager',
            assignedAt: app.clock.now,
            status: AssignedStatus.planned,
          ),
      ]),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('check-button')));
      await Future<void>.delayed(const Duration(seconds: 2));
    });
    await tester.pumpAndSettle();
    expect(find.text('GO'), findsOneWidget);

    // Start asks first, then the active task screen takes over.
    await tester.tap(find.textContaining('Start task at'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('confirm-start-button')));
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pumpAndSettle();
    expect(find.text('Active task'), findsOneWidget);
    expect(app.myActive, isNotNull);

    // No data on the phone: a worse forecast waits, then goes by SMS.
    await tester.runAsync(() async {
      await app.setPhoneData(false);
      await app.simulateForecastRun();
    });
    await tester.pumpAndSettle();
    expect(app.room.events.any((e) => e.text.contains('Forecast run 2 (simulated)')), isTrue);
    expect(app.room.smsCount, 0);
    await tester.runAsync(() => app.advanceClock(const Duration(minutes: 31)));
    await tester.pumpAndSettle();
    final sms = app.room.events.where((e) => e.channel == AlertChannel.sms).toList();
    expect(sms, hasLength(1));
    expect(sms.single.text, startsWith('To ${app.profile!.name}:'));

    // Stop the app's 5-second ticker so the test can end.
    await tester.pumpWidget(const SizedBox());
    app.dispose();
  });
}
