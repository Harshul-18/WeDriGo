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
import 'package:wedrigo/ui/screens/manager_plan_screen.dart';

void main() {
  testWidgets('manager screen: one list of all six tasks, five days, best day pinned', (tester) async {
    final manager = Profile.demo.copyWith(role: Role.manager);
    // Scenario s3a: Schonwohld, "today" Thu 9 Jan 2025, so the five days
    // start on Fri 10 Jan.
    SharedPreferences.setMockInitialValues({
      'profile': jsonEncode(manager.toJson()),
      'site': 'schonwohld',
      'demo_clock': ['2025-01-09T06:10:00.000Z', DateTime.now().toIso8601String()],
    });
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const WeDriGoApp());
    await tester.pumpAndSettle();

    // Same layout as the technician: switch, one task list, site, first day.
    expect(find.byType(ManagerPlanScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('status-sheet')), findsNothing); // no task yet
    expect(find.byKey(const ValueKey('input-mode')), findsOneWidget);
    expect(find.byKey(const ValueKey('from-picker')), findsOneWidget);
    expect(find.text('Look ahead'), findsNothing); // fixed 5-day horizon
    expect(find.text('Site tasks'), findsNothing); // no 3 + 3 split

    await tester.tap(find.byKey(const ValueKey('task-dropdown')));
    await tester.pumpAndSettle();
    final app = Provider.of<AppState>(tester.element(find.byType(ManagerPlanScreen)), listen: false);
    expect(app.planTasks, hasLength(6));
    for (final t in app.planTasks) {
      expect(find.text(t.label), findsWidgets);
    }

    await tester.runAsync(() async {
      await tester.tap(find.text('Site access and authorization').last);
      await Future<void>.delayed(const Duration(seconds: 2));
    });
    await tester.pumpAndSettle();

    // Site access at Schonwohld from Fri 10 Jan (bundled organisers'
    // forecast): No-Go, Go, Go, No-Go, No-Go. Sat 11 Jan is the best day.
    expect(find.byKey(const ValueKey('week-card')), findsOneWidget);
    expect(find.text('10 Jan'), findsWidgets);
    expect(find.text('14 Jan'), findsOneWidget);
    expect(find.text('15 Jan'), findsNothing);
    // The best day is a plain card in the page, not a pinned alert, and it
    // has no assign button.
    expect(tester.widget<Text>(find.byKey(const ValueKey('best-day-title'))).data, 'Best day: Sat 11 Jan');
    expect(find.byKey(const ValueKey('status-sheet')), findsNothing);
    expect(find.text('Assign this day'), findsNothing);

    // Assigning happens in the day: tap the card, assign, then take it back.
    await tester.tap(find.byKey(const ValueKey('best-day')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Assign to a technician'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Max Schulz'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Assign to Max Schulz'));
    await tester.pumpAndSettle();
    expect(app.assigned, hasLength(1));
    expect(find.text('Undo'), findsOneWidget); // snackbar right after assigning
    await tester.pump(const Duration(seconds: 7)); // it hides by itself
    await tester.pumpAndSettle();
    expect(find.text('Undo'), findsNothing);
    await tester.tap(find.text('Unassign Max Schulz'));
    await tester.pumpAndSettle();
    expect(app.assigned, isEmpty);
    // Undo puts it back.
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(app.assigned, hasLength(1));

    // A No-Go day lists every limit, the broken ones first.
    await tester.tap(find.text('Plan').first); // the back link
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('13 Jan'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('13 Jan'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('limit-table')));
    await tester.pumpAndSettle();
    expect(find.textContaining('limits break'), findsOneWidget);
    expect(find.textContaining('Too high'), findsWidgets);

    // Let the last snackbar time out before the app is taken down.
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    app.dispose();
  });
}
