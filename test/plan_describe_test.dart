// Runs alone in its own file, like technician_plan_test: app start-up caches
// assets and preferences.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:wedrigo/data/repositories.dart';
import 'package:wedrigo/main.dart';
import 'package:wedrigo/state/app_state.dart';
import 'package:wedrigo/ui/screens/technician_plan_screen.dart';

void main() {
  testWidgets('Describe is a mock that fills the same form as Select', (tester) async {
    SharedPreferences.setMockInitialValues({'profile': jsonEncode(Profile.demo.toJson())});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const WeDriGoApp());
    await tester.pumpAndSettle();
    final app = Provider.of<AppState>(tester.element(find.byType(TechnicianPlanScreen)), listen: false);

    // Select first; one view at a time.
    expect(find.byKey(const ValueKey('task-dropdown')), findsOneWidget);
    expect(find.byKey(const ValueKey('describe-field')), findsNothing);
    await tester.tap(find.text('Describe'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('task-dropdown')), findsNothing);
    expect(find.text('We understood'), findsOneWidget);

    // Typing changes nothing until "Use these details".
    await tester.enterText(find.byKey(const ValueKey('describe-field')), 'Tower inspection tomorrow at 10:30');
    await tester.pumpAndSettle();
    expect(app.form.taskId, isNull);
    expect(find.text('Tower/nacelle inspection'), findsOneWidget);
    expect(find.text('Tomorrow, 10:30'), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('use-details')));
      await Future<void>.delayed(const Duration(seconds: 1));
    });
    await tester.pumpAndSettle();
    // Back in Select, with the same task and start.
    expect(app.inputMode, PlanInputMode.select);
    expect(app.form.taskId, 'tower_inspection');
    expect(app.form.startMinutes, 10 * 60 + 30);
    expect(find.text('Tomorrow, 10:30'), findsOneWidget);

    // The mic is a mock: it writes an example sentence.
    await tester.tap(find.text('Describe'));
    await tester.pumpAndSettle();
    expect(find.text('Tower inspection tomorrow at 10:30'), findsOneWidget); // kept
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('mic-button')));
      await Future<void>.delayed(const Duration(milliseconds: 1500));
    });
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byKey(const ValueKey('describe-field'))).controller!.text,
        contains('at FAKE test site tomorrow at 8'));

    await tester.pumpWidget(const SizedBox());
    app.dispose();
  });
}
