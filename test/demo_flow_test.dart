// Runs alone in its own file: the app's start-up caches assets and
// preferences, which cannot be shared between two widget tests that both
// start the app.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:wedrigo/main.dart';
import 'package:wedrigo/state/app_state.dart';

void main() {
  testWidgets('offline demo: check, start task, forecast update by push', (tester) async {
    SharedPreferences.setMockInitialValues({});
    // No microphone or speaker on the test machine: these phone plugins do nothing.
    for (final name in ['com.llfbandit.record/messages', 'flutter_tts']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(name), (call) async => null);
    }
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const WeDriGoApp());
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue')); // first start: the profile screen
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pumpAndSettle();

    // No network in tests: the check must fall back to the bundled demo copy.
    await tester.runAsync(() async {
      await tester.tap(find.text('Tower/nacelle inspection'));
      await tester.pump();
      await tester.tap(find.text('Check'));
      await Future<void>.delayed(const Duration(seconds: 2));
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('Bundled'), findsOneWidget);

    final start = find.textContaining('Start task at');
    // Tower inspection at Suderdeich tomorrow (Fri 3 Jan) is a Delay from 08:40.
    expect(start, findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(start);
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('Task started'), findsOneWidget);
    expect(find.text('Undo (10 s)'), findsOneWidget);

    // What the demo panel's "Simulate forecast run" does: a storm 40 min
    // from now. The phone has data, so the crew gets a push.
    final app = Provider.of<AppState>(tester.element(find.text('Plan').first), listen: false);
    expect(app.room.active, hasLength(1));
    await tester.runAsync(() async {
      await app.simulateForecastRun();
    });
    await tester.pumpAndSettle();
    expect(app.room.events.any((e) => e.text.contains('Forecast run 2 (simulated)')), isTrue);
    expect(app.room.pushCount, greaterThan(0));

    await tester.pumpWidget(const SizedBox()); // closes the app and its timer
  });
}
