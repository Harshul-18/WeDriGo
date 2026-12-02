// Runs alone in its own file: the app's start-up caches assets and
// preferences, which cannot be shared between two widget tests that both
// start the app.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:wedrigo/main.dart';

void main() {
  testWidgets('offline demo: check, start task, forecast update by SMS', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const WeDriGoApp());
    await tester.pumpAndSettle();

    // No network in tests: the check must fall back to the bundled demo copy.
    await tester.runAsync(() async {
      await tester.tap(find.text('Check'));
      await Future<void>.delayed(const Duration(seconds: 2));
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('Bundled demo copy'), findsOneWidget);

    final start = find.textContaining('Start task at');
    // 1 Jan 2025 at Osnabrück is a Delay with a later slot to start.
    expect(start, findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(start);
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('On the job'), findsOneWidget);

    await tester.tap(find.text('Crews'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Technician phone has data'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('Simulate new forecast run'));
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('Forecast run 2 (simulated)'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.text('+30 min'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('To Crew B lead'), findsWidgets);
  });
}
