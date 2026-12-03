// Runs alone in its own file, like technician_plan_test: app start-up caches
// assets and preferences.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:wedrigo/core/rules.dart';
import 'package:wedrigo/data/repositories.dart';
import 'package:wedrigo/main.dart';
import 'package:wedrigo/state/app_state.dart';
import 'package:wedrigo/ui/screens/people_screen.dart';
import 'package:wedrigo/ui/screens/result_screen.dart';
import 'package:wedrigo/ui/screens/schedule_screen.dart';

void main() {
  test('hook gust from the 100 m wind matches the 10 m formula', () {
    // 10 m wind = 100 m wind / 10^0.14, so the factor shrinks by 10^0.14.
    expect(
      hookGustFactorFrom100m(50),
      closeTo(hookGustFactor(50) / 1.3804, 0.001),
    );
    expect(hookGustFactorFrom100m(100), closeTo(1.29, 0.01));
  });

  testWidgets(
    'Schedule tab: example week uses paired technicians and shows the weather row',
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

      await tester.tap(find.text('Schedule'));
      await tester.pumpAndSettle();
      expect(find.byType(ScheduleScreen), findsOneWidget);
      final app = Provider.of<AppState>(
        tester.element(find.byType(ScheduleScreen)),
        listen: false,
      );

      // Empty week: offer example jobs, placed only on days the weather allows.
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('seed-week')));
        await Future<void>.delayed(const Duration(seconds: 3));
      });
      await tester.pumpAndSettle();
      expect(app.assigned, isNotEmpty);
      expect(app.assigned.every((j) => app.hasTwoTechnicians(j.id)), isTrue);
      for (final j in app.assigned) {
        final week = await tester.runAsync(
          () => app.checkDays(
            app.siteById(j.siteId),
            app.rules.tasks[j.taskId]!,
            app.clock.today,
            7,
          ),
        );
        final day = week!.days.firstWhere(
          (d) =>
              d.day ==
              app.clock.today.add(
                Duration(days: j.start.difference(week.days.first.day).inDays),
              ),
        );
        expect(day.assessment, isNotNull);
      }

      // Picking a task shows its weather row; picking a day shows the details.
      await tester.tap(find.byKey(const ValueKey('schedule-task')));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text('Crane operation').last);
        await Future<void>.delayed(const Duration(seconds: 1));
      });
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('weather-row')), findsOneWidget);
      final firstJob = app.assigned.first;
      await tester.tap(
        find
            .text(
              '${app.clock.today.add(Duration(days: firstJob.start.difference(app.clock.today).inDays)).day}',
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('day-detail')), findsOneWidget);

      // Tapping a job in the day details opens that task's day screen.
      final job = find.byKey(ValueKey('schedule-job-${firstJob.id}'));
      await tester.ensureVisible(job);
      await tester.pumpAndSettle();
      await tester.tap(job);
      await tester.pumpAndSettle();
      expect(find.byType(ResultScreen), findsOneWidget);
      expect(find.textContaining(firstJob.taskLabel), findsWidgets);
      await tester.tap(find.text('Schedule').first);
      await tester.pumpAndSettle();
      expect(find.byType(ResultScreen), findsNothing);

      // People overview from the ⋮ menu.
      await tester.tap(find.byKey(const ValueKey('more-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('People'));
      await tester.pumpAndSettle();
      expect(find.byType(PeopleScreen), findsOneWidget);
      expect(find.text('Max Schulz'), findsOneWidget);
      expect(find.text('Lea Hoffmann'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      app.dispose();
    },
  );
}
