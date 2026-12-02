// Runs alone in its own file, like demo_flow_test: app start-up caches assets
// and preferences.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:wedrigo/data/control_room.dart';
import 'package:wedrigo/core/rules.dart' show Role;
import 'package:wedrigo/data/repositories.dart';
import 'package:wedrigo/main.dart';
import 'package:wedrigo/state/app_state.dart';
import 'package:wedrigo/ui/screens/technician_plan_screen.dart';

void main() {
  testWidgets('Danger: verdict read first, explained on tap, next safe day, tell manager', (tester) async {
    const profile = Profile(
      name: 'Alex Test',
      phone: '+49 151 0000 0002',
      role: Role.technician,
      managerName: 'Lea Hoffmann',
      managerPhone: '+49 151 0000 0103',
    );
    SharedPreferences.setMockInitialValues({'profile': jsonEncode(profile.toJson())});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();

    await tester.pumpWidget(const WeDriGoApp());
    await tester.pumpAndSettle();
    final app = Provider.of<AppState>(tester.element(find.byType(TechnicianPlanScreen)), listen: false);

    // Fri 6 Feb 2026 on the fake site is a storm all day: Danger.
    app.tech.day = DateTime.utc(2026, 2, 6);
    await tester.tap(find.byKey(const ValueKey('task-dropdown')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('Blade delamination repair').last);
      await Future<void>.delayed(const Duration(seconds: 1));
    });
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const ValueKey('status-text'))).data, 'Danger');

    // Screen readers reach the verdict before the form.
    final order = tester.semantics.simulatedAccessibilityTraversal().map((n) => n.label).toList();
    final verdictAt = order.indexWhere((l) => l.contains('Danger'));
    final taskAt = order.indexWhere((l) => l.contains('Task'));
    expect(verdictAt, isNonNegative);
    expect(taskAt, isNonNegative);
    expect(verdictAt, lessThan(taskAt));

    // Tapping the card explains the verdicts.
    await tester.tap(find.byKey(const ValueKey('status-card-tap')), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.text('What the verdicts mean'), findsOneWidget);
    Navigator.of(tester.element(find.text('What the verdicts mean'))).pop();
    await tester.pumpAndSettle();

    // Tell the site manager: one simulated SMS, at most one segment.
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('tell-manager')));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    final sms = app.room.events.where((e) => e.channel == AlertChannel.sms).toList();
    expect(sms, hasLength(1));
    expect(sms.single.text, startsWith('To Lea Hoffmann: WeDriGo: Alex Test cannot do'));
    expect(sms.single.text.length - 'To Lea Hoffmann: '.length, lessThanOrEqualTo(160));

    // Find the next safe day: the start moves to a later day, in working
    // hours, and the verdict is no longer Danger.
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('next-safe-day')));
      await Future<void>.delayed(const Duration(seconds: 1));
    });
    await tester.pumpAndSettle();
    expect(app.tech.day.isAfter(DateTime.utc(2026, 2, 6)), isTrue);
    expect(app.tech.startMinutes, inInclusiveRange(7 * 60, 19 * 60));
    expect(tester.widget<Text>(find.byKey(const ValueKey('status-text'))).data, isNot('Danger'));

    semantics.dispose();
    await tester.pumpWidget(const SizedBox());
    app.dispose();
  });
}
