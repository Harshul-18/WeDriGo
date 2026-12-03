// Runs alone in its own file, like demo_flow_test: app start-up caches assets
// and preferences.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:wedrigo/data/repositories.dart';
import 'package:provider/provider.dart';

import 'package:wedrigo/main.dart';
import 'package:wedrigo/state/app_state.dart';
import 'package:wedrigo/ui/screens/technician_plan_screen.dart';

void main() {
  testWidgets(
    'technician screen: no role switch, Check opens the result; Start later saves to My jobs',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'profile': jsonEncode(Profile.demo.toJson()),
      });
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const WeDriGoApp());
      await tester.pumpAndSettle();

      // No status card until a task is chosen.
      expect(find.byKey(const ValueKey('status-sheet')), findsNothing);
      expect(find.text('FAKE test site (synthetic data)'), findsOneWidget);
      expect(find.text('Manager'), findsNothing); // role comes from the account
      expect(find.byKey(const ValueKey('task-dropdown')), findsOneWidget);
      // Nothing to explain before a task is chosen.
      expect(find.byKey(const ValueKey('reason-card')), findsNothing);

      // One button: calendar and time in the same dialog.
      await tester.tap(find.byKey(const ValueKey('start-picker')));
      await tester.pumpAndSettle();
      expect(find.byType(CalendarDatePicker), findsOneWidget);
      expect(find.byKey(const ValueKey('start-picker-hour')), findsOneWidget);
      expect(find.byKey(const ValueKey('start-picker-minute')), findsOneWidget);
      expect(find.text('Start time (local)'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('Tomorrow, 08:00'), findsOneWidget);

      // Check stays off until a task is picked.
      final check = find.byKey(const ValueKey('check-button'));
      expect(check, findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('task-dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Blade delamination repair').last);
      await tester.pumpAndSettle();
      // The chosen task is remembered for the next start.
      expect(
        (await SharedPreferences.getInstance()).getString('plan_task'),
        'blade_delamination_repair',
      );

      // Check opens the result screen (bundled forecast, no network in tests).
      // The API is off before the hackathon: the fake test site is the default,
      // and its "tomorrow" (Tue 3 Feb 2026) is calm.
      await tester.runAsync(() async {
        await tester.tap(check);
        await Future<void>.delayed(const Duration(seconds: 2));
      });
      await tester.pumpAndSettle();
      expect(find.text('GO'), findsOneWidget);
      expect(find.text('Start task at 08:00'), findsOneWidget);
      expect(find.byKey(const ValueKey('start-later')), findsOneWidget);
      await tester.tap(find.text('Start task at 08:00'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Another technician needs to be assigned before you can start.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      // Start later: asks about the calendar, then saves to My jobs only.
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('start-later')));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();
      expect(find.text('Save to your calendar too?'), findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('jobs-only')));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();
      final state = Provider.of<AppState>(
        tester.element(find.byType(TechnicianPlanScreen)),
        listen: false,
      );
      expect(state.myJobs, hasLength(1));
      expect(state.myJobs.single.taskId, 'blade_delamination_repair');
      expect(
        find.byKey(const ValueKey('check-button')),
        findsOneWidget,
      ); // back on Plan

      // Stop the app's 5-second ticker so the test can end.
      final app = Provider.of<AppState>(
        tester.element(find.byType(TechnicianPlanScreen)),
        listen: false,
      );
      await tester.pumpWidget(const SizedBox());
      app.dispose();
    },
  );
}
