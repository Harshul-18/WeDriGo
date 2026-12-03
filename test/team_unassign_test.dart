// Runs alone in its own file: app start-up caches assets and preferences.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:wedrigo/data/repositories.dart';
import 'package:wedrigo/main.dart';
import 'package:wedrigo/state/app_state.dart';
import 'package:wedrigo/ui/screens/root_screen.dart';
import 'package:wedrigo/ui/widgets/basics.dart';

void main() {
  testWidgets(
    'a team of three: one Unassign opens a sheet to choose who leaves',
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
      final root = tester.element(find.byType(RootScreen));
      final app = Provider.of<AppState>(root, listen: false);

      final task = app.rules.tasks['tower_inspection']!;
      final start = AppState.workStart(
        app.clock.today.add(const Duration(days: 3)),
      );
      final team = [
        for (final (i, name) in [
          'Max Schulz',
          'Sara Klein',
          'Tom Richter',
        ].indexed)
          AssignedJob(
            id: 'trio-$i',
            teamId: 'trio',
            assignee: name,
            siteId: app.form.siteId,
            siteLabel: app.siteById(app.form.siteId).label,
            taskId: task.id,
            taskLabel: task.label,
            start: start,
            end: start.add(const Duration(hours: 2)),
            from: 'Site manager',
            assignedAt: app.clock.now,
          ),
      ];
      await tester.runAsync(() => app.restoreJobs(team));
      await tester.pumpAndSettle();

      // The state rule: those who stay are 0 or at least two.
      expect(unassignLabel(app, [team.first]), 'Unassign technicians…');
      expect(
        () => app.unassignMembers('trio-0', {'trio-0', 'trio-1'}),
        throwsArgumentError,
      );

      // The sheet: tick two, which would leave one alone, so no confirm.
      unawaited(unassignWithUndo(root, app, [team.first]));
      await tester.pumpAndSettle();
      expect(find.text('Choose who to unassign'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('unassign-Max Schulz')));
      await tester.pumpAndSettle();
      expect(find.text('Unassign Max Schulz'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('unassign-Sara Klein')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Tom Richter would be left alone'),
        findsOneWidget,
      );
      final confirm = tester.widget<InkWell>(
        find.descendant(
          of: find.byKey(const ValueKey('unassign-confirm')),
          matching: find.byType(InkWell),
        ),
      );
      expect(confirm.onTap, isNull);

      // Keep Sara: Max leaves, Sara and Tom stay as a pair.
      await tester.tap(find.byKey(const ValueKey('unassign-Sara Klein')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Sara Klein, Tom Richter stay'),
        findsOneWidget,
      );
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('unassign-confirm')));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();
      expect(
        app.assigned.where((j) => j.teamId == 'trio').map((j) => j.assignee),
        ['Sara Klein', 'Tom Richter'],
      );
      expect(app.hasTwoTechnicians('trio-1'), isTrue);
      // Now a pair: removed together, no sheet.
      expect(unassignLabel(app, [team[1]]), 'Unassign both technicians');

      // A day with a pair and someone alone (as from an older version):
      // still one button, and the sheet lists all three.
      final lone = AssignedJob(
        id: 'lone',
        assignee: 'Anna Becker',
        siteId: team.first.siteId,
        siteLabel: team.first.siteLabel,
        taskId: task.id,
        taskLabel: task.label,
        start: start,
        end: start.add(const Duration(hours: 2)),
        from: 'Site manager',
        assignedAt: app.clock.now,
      );
      await tester.runAsync(() => app.restoreJobs([lone]));
      final day = [team[1], lone];
      expect(unassignLabel(app, day), 'Unassign technicians…');
      // Removing the person alone is fine; splitting the pair is not.
      expect(app.unassignProblem({'lone'}), isNull);
      expect(app.unassignProblem({'trio-1'}), contains('Tom Richter'));
      unawaited(unassignWithUndo(root, app, day));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('unassign-Anna Becker')),
        findsOneWidget,
      );
      expect(find.textContaining('Alone · needs a partner'), findsOneWidget);
      expect(find.textContaining('With Tom Richter'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('unassign-everyone')));
      await tester.pumpAndSettle();
      expect(find.text('Unassign everyone'), findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('unassign-confirm')));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();
      expect(
        app.assigned.where((j) => j.taskId == task.id && j.start == start),
        isEmpty,
      );

      // Older jobs without a team id, assigned one by one to the same task,
      // site and time, are one team: no "needs a second technician".
      AssignedJob legacy(String id, String who) => AssignedJob(
        id: id,
        assignee: who,
        siteId: lone.siteId,
        siteLabel: lone.siteLabel,
        taskId: task.id,
        taskLabel: task.label,
        start: start.add(const Duration(hours: 4)),
        end: start.add(const Duration(hours: 6)),
        from: 'Site manager',
        assignedAt: app.clock.now,
        status: AssignedStatus.planned,
      );
      await tester.runAsync(
        () => app.restoreJobs([
          legacy('old-1', 'Sara Klein'),
          legacy('old-2', 'Tom Richter'),
        ]),
      );
      expect(app.hasTwoTechnicians('old-1'), isTrue);
      expect(
        app.jobsNeedingSecondTechnician.any((j) => j.id.startsWith('old')),
        isFalse,
      );
      expect(
        unassignLabel(app, [app.assigned.firstWhere((j) => j.id == 'old-1')]),
        'Unassign both technicians',
      );

      await tester.pumpWidget(const SizedBox());
      app.dispose();
    },
  );
}
