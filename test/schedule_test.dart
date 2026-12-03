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
}
