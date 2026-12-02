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
  testWidgets('technician screen: no role switch, status starts at "No task selected"', (tester) async {
    SharedPreferences.setMockInitialValues({'profile': jsonEncode(Profile.demo.toJson())});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const WeDriGoApp());
    await tester.pumpAndSettle();

    expect(find.text('No task selected'), findsOneWidget);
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

    // Picking a task runs the check (bundled forecast, no network in tests).
    await tester.tap(find.byKey(const ValueKey('task-dropdown')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('Blade delamination repair').last);
      await Future<void>.delayed(const Duration(seconds: 2));
    });
    await tester.pumpAndSettle();
    final status = tester.widget<Text>(find.byKey(const ValueKey('status-text'))).data;
    // The API is off before the hackathon: the fake test site is the default,
    // and its "tomorrow" (Tue 3 Feb 2026) is calm.
    expect(status, 'You can work');
    expect(tester.widget<Text>(find.byKey(const ValueKey('action-line'))).data, startsWith('Work 08:00'));
    expect(
      find.descendant(of: find.byKey(const ValueKey('reason-card')), matching: find.textContaining('weather limits hold')),
      findsOneWidget,
    );
    // The chosen task is remembered for the next start.
    expect((await SharedPreferences.getInstance()).getString('technician_task'), 'blade_delamination_repair');
    await tester.scrollUntilVisible(find.text('FAKE test data (synthetic), not a real forecast.'), 200,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('FAKE test data (synthetic), not a real forecast.'), findsOneWidget);

    // Stop the app's 5-second ticker so the test can end.
    final app = Provider.of<AppState>(tester.element(find.byType(TechnicianPlanScreen)), listen: false);
    await tester.pumpWidget(const SizedBox());
    app.dispose();
  });
}
