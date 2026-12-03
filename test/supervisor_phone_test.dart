// Runs alone in its own file: app start-up caches assets and preferences.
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
import 'package:wedrigo/ui/screens/settings_screen.dart';

void main() {
  test('phone number check', () {
    expect(isPhoneNumber('+49 151 0000 0103'), isTrue);
    expect(isPhoneNumber('(0421) 123-456'), isTrue);
    expect(isPhoneNumber('12'), isFalse);
    expect(isPhoneNumber('call me'), isFalse);
  });

  testWidgets('technician sets the supervisor phone in Settings', (tester) async {
    SharedPreferences.setMockInitialValues({
      'profile': jsonEncode(Profile.demo.toJson()), // no manager number
    });
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    rootBundle.clear();
    await tester.pumpWidget(const WeDriGoApp());
    for (var i = 0; i < 50 && find.byType(RootScreen).evaluate().isEmpty; i++) {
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

    await tester.tap(find.byKey(const ValueKey('avatar')));
    await tester.pumpAndSettle();
    expect(find.text('Add number'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('supervisor-phone')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('supervisor-phone-field')),
      'not a number',
    );
    await tester.tap(find.byKey(const ValueKey('supervisor-phone-save')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Use digits'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('supervisor-phone-field')),
      '+49 151 0000 0103',
    );
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('supervisor-phone-save')));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(app.profile!.managerPhone, '+49 151 0000 0103');
    expect(find.text('+49 151 0000 0103'), findsOneWidget);
    expect(find.text('Opens your phone app with the number filled in.'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    app.dispose();
  });
}
