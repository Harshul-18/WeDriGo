// Runs alone in its own file: app start-up caches assets and preferences.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:wedrigo/core/format.dart';
import 'package:wedrigo/data/repositories.dart';
import 'package:wedrigo/main.dart';
import 'package:wedrigo/state/app_state.dart';
import 'package:wedrigo/ui/screens/result_screen.dart';
import 'package:wedrigo/ui/screens/root_screen.dart';

void main() {
  testWidgets(
    'a one-person job warns the technician and prompts the manager to add a partner',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'profile': jsonEncode(Profile.demo.toJson()),
      });
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      rootBundle.clear();
      await tester.pumpWidget(const WeDriGoApp());
      for (
        var i = 0;
        i < 50 && find.byType(RootScreen).evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      final app = Provider.of<AppState>(
        tester.element(find.byType(RootScreen)),
        listen: false,
      );
      final task = app.rules.tasks['blade_delamination_repair']!;
      final day = app.clock.today.add(const Duration(days: 1));
      final start = AppState.workStart(day);
      final job = AssignedJob(
        id: 'legacy-single-person',
        assignee: app.profile!.name,
        siteId: app.form.siteId,
        siteLabel: app.siteById(app.form.siteId).label,
        taskId: task.id,
        taskLabel: task.label,
        start: start,
        end: start.add(const Duration(hours: 2)),
        from: 'Site manager',
        assignedAt: app.clock.now,
      );
      app.assigned.add(job);
      await app.jobsRepository.save(app.assigned);
      app.notifyListeners();

      await tester.tap(find.text('My jobs'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text('Check this job'));
        await Future<void>.delayed(const Duration(seconds: 2));
      });
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('second-technician-dialog')),
        findsOneWidget,
      );
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('second-technician-dialog')),
        findsNothing,
      );
      expect(find.byType(ResultScreen), findsOneWidget);
      await tester.drag(
        find.descendant(
          of: find.byType(ResultScreen),
          matching: find.byType(ListView),
        ),
        const Offset(0, -500),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('second-technician-warning')),
        findsOneWidget,
      );
      expect(find.textContaining('Start task at'), findsOneWidget);
      await tester.tap(find.textContaining('Start task at'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      await tester.runAsync(
        () => app.addTechniciansToJob(job.id, ['Max Schulz']),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('second-technician-warning')),
        findsNothing,
      );
      expect(app.hasTwoTechnicians(job.id), isTrue);

      final managerJob = AssignedJob(
        id: 'legacy-single-manager',
        assignee: app.phoneTechnician,
        siteId: app.form.siteId,
        siteLabel: app.siteById(app.form.siteId).label,
        taskId: task.id,
        taskLabel: task.label,
        start: AppState.workStart(day.add(const Duration(days: 2))),
        end: AppState.workStart(day.add(const Duration(days: 2)))
            .add(const Duration(hours: 2)),
        from: 'Site manager',
        assignedAt: app.clock.now,
        status: AssignedStatus.planned,
      );
      app.assigned.add(managerJob);
      await app.jobsRepository.save(app.assigned);
      app.notifyListeners();
      await tester.runAsync(app.switchRole);
      await tester.pumpAndSettle();
      expect(
        find.text('${managerJob.assignee} needs a second technician'),
        findsOneWidget,
      );
      expect(find.byType(AlertDialog), findsNothing);
      await tester.tap(find.text('Add another technician'));
      await tester.pumpAndSettle();
      expect(find.text('Choose a technician'), findsOneWidget);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sara Klein'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add technician').last);
      await tester.pumpAndSettle();
      expect(app.hasTwoTechnicians(managerJob.id), isTrue);
      expect(
        find.byKey(ValueKey('second-technician-request-${managerJob.teamKey}')),
        findsNothing,
      );

      await tester.runAsync(app.switchRole);
      await tester.pumpAndSettle();
      final mainCheckJob = AssignedJob(
        id: 'main-check-single-person',
        assignee: app.profile!.name,
        siteId: app.form.siteId,
        siteLabel: app.siteById(app.form.siteId).label,
        taskId: task.id,
        taskLabel: task.label,
        start: AppState.workStart(day.add(const Duration(days: 3))),
        end: AppState.workStart(day.add(const Duration(days: 3)))
            .add(const Duration(hours: 2)),
        from: 'Site manager',
        assignedAt: app.clock.now,
      );
      app.assigned.add(mainCheckJob);
      await app.jobsRepository.save(app.assigned);
      app.notifyListeners();
      app.update(() {
        app.form
          ..taskId = task.id
          ..day = siteDay(mainCheckJob.start)
          ..startMinutes = siteMinutes(mainCheckJob.start);
      });
      final mainCheck = await tester.runAsync(app.checkTechnicianForm);
      expect(mainCheck!.assignedJobId, mainCheckJob.id);
      expect(mainCheck.requiresPairedAssignment, isTrue);
      await expectLater(app.startTask(mainCheck), throwsA(isA<StateError>()));
      app.update(() => app.form.startMinutes += 60);
      final checkWithoutJob = await tester.runAsync(app.checkTechnicianForm);
      expect(checkWithoutJob!.assignedJobId, isNull);
      expect(checkWithoutJob.requiresPairedAssignment, isTrue);
      await expectLater(
        app.startTask(checkWithoutJob),
        throwsA(isA<StateError>()),
      );
      Navigator.of(tester.element(find.byKey(const ValueKey('check-button'))))
          .push(
            MaterialPageRoute<void>(
              builder: (_) => ResultScreen(result: mainCheck),
            ),
          );
      await tester.pumpAndSettle();
      await tester.drag(
        find.descendant(
          of: find.byType(ResultScreen),
          matching: find.byType(ListView),
        ),
        const Offset(0, -500),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('second-technician-warning')),
        findsOneWidget,
      );

      await tester.pumpWidget(const SizedBox());
      app.dispose();
    },
  );
}
