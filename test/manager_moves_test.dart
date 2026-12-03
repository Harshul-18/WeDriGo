// Runs alone in its own file, like manager_plan_test: app start-up caches
// assets and preferences.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:wedrigo/core/format.dart';
import 'package:wedrigo/core/rules.dart';
import 'package:wedrigo/data/repositories.dart';
import 'package:wedrigo/main.dart';
import 'package:wedrigo/state/app_state.dart';
import 'package:wedrigo/ui/screens/manager_plan_screen.dart';
import 'package:wedrigo/ui/screens/schedule_screen.dart';

void main() {
  testWidgets(
    'manager moves the work slot, sees "Assigned" above the button, drags the job on the Schedule',
    (tester) async {
      final manager = Profile.demo.copyWith(role: Role.manager);
      SharedPreferences.setMockInitialValues({
        'profile': jsonEncode(manager.toJson()),
      });
      tester.view.physicalSize = const Size(390, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const WeDriGoApp());
      await tester.pumpAndSettle();

      final app = Provider.of<AppState>(
        tester.element(find.byType(ManagerPlanScreen)),
        listen: false,
      );
      await tester.tap(find.byKey(const ValueKey('task-dropdown')));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text('Tower/nacelle inspection').last);
        await Future<void>.delayed(const Duration(seconds: 2));
      });
      await tester.pumpAndSettle();

      // Fake test site, Tue 3 Feb is calm: the slot starts with working hours.
      await tester.tap(find.byKey(const ValueKey('best-day')));
      await tester.pumpAndSettle();
      final firstStart = AppState.workStart(DateTime(2026, 2, 3));
      expect(find.text('Assign to a technician'), findsOneWidget);

      // Drag the black box to the right: the slot moves, all limits still hold.
      await tester.ensureVisible(find.byKey(const ValueKey('slot-handle')));
      await tester.pumpAndSettle();
      await tester.drag(
        find.byKey(const ValueKey('slot-handle')),
        const Offset(60, 0),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Drag the black box to move the work slot.'),
        findsOneWidget,
      );
      expect(find.text('Assign to a technician'), findsNothing);
      expect(find.text('All 8 limits hold during the work'), findsOneWidget);
      await tester.drag(
        find.byType(ListView).first,
        const Offset(0, 1500),
      ); // back to the banner
      await tester.pumpAndSettle();
      expect(find.textContaining('Moved by you'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('assign-day')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Max Schulz'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sara Klein'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Assign 2 technicians'));
      await tester.pumpAndSettle();
      expect(app.assigned, hasLength(2));
      final job = app.assigned.firstWhere((j) => j.assignee == 'Max Schulz');
      expect(job.start.isAfter(firstStart), isTrue);
      expect(job.needs, const Duration(hours: 2));

      // "Assigned to …" pops up right above the button, not at the bottom.
      final bubble = tester.getRect(find.byKey(const ValueKey('toast-above')));
      final button = tester.getRect(find.byKey(const ValueKey('assign-day')));
      expect(bubble.bottom, lessThanOrEqualTo(button.top));
      expect(bubble.bottom, greaterThan(button.top - 40));
      expect(find.byType(SnackBar), findsNothing);
      await tester.pump(const Duration(seconds: 7)); // it hides by itself
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('toast-above')), findsNothing);

      // On the Schedule, drag the job one day to the right: same time of day,
      // the weather allows it on Wed 4 Feb.
      await tester.tap(find.text('Plan').first); // the back link
      await tester.pumpAndSettle();
      await tester.tap(find.text('Schedule'));
      await tester.pumpAndSettle();
      expect(find.byType(ScheduleScreen), findsOneWidget);
      final block = find.byKey(ValueKey('drag-job-${job.id}'));
      expect(block, findsOneWidget);
      // One day column to the right.
      final column =
          tester.getCenter(find.text('4').first).dx -
          tester.getCenter(find.text('3').first).dx;
      await tester.runAsync(() async {
        await tester.drag(block, Offset(column, 0));
        await Future<void>.delayed(const Duration(seconds: 2));
      });
      await tester.pumpAndSettle();
      final moved = app.assigned.firstWhere((j) => j.id == job.id);
      expect(siteDay(moved.start), DateTime.utc(2026, 2, 4));
      expect(
        app.assigned.every((j) => siteDay(j.start) == DateTime.utc(2026, 2, 4)),
        isTrue,
      );
      expect(
        moved.start.difference(AppState.workStart(DateTime(2026, 2, 4))),
        job.start.difference(AppState.workStart(DateTime(2026, 2, 3))),
      );
      expect(moved.assignee, 'Max Schulz');
      expect(
        find.textContaining('Moved Tower/nacelle inspection'),
        findsOneWidget,
      );

      // Undo puts it back.
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(
        app.assigned.every((j) => siteDay(j.start) == DateTime.utc(2026, 2, 3)),
        isTrue,
      );

      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      app.dispose();
    },
  );
}
