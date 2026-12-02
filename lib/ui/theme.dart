// Colours, text styles and shapes. One design for iOS and Android.

import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

class AppColors {
  static const background = Color(0xFFF2F2F7);
  static const card = Color(0xFFFFFFFF);
  static const text = Color(0xFF000000);

  /// #3C3C43 at 60 %.
  static const secondary = Color(0x993C3C43);

  /// #3C3C43 at 29 %.
  static const separator = Color(0x4A3C3C43);

  /// Light grey for segmented-control tracks and picker pills.
  static const fill = Color(0x1F767680);

  static const accent = Color(0xFF0088FF);
  static const accentTint = Color(0x260088FF);

  // Status colours: only for Go, Delay and No-Go (and matching states).
  static const go = Color(0xFF34C759);
  static const delay = Color(0xFFFF9500);
  static const noGo = Color(0xFFFF3B30);
  static const grey = Color(0xFF8E8E93);

  /// Yellow warning: a limit breaks near the planned work.
  static const warning = Color(0xFFFFCC00);
  static const warningText = Color(0xFF7A5C00);

  /// Lock-screen background for the simulated SMS.
  static const lockScreen = Color(0xFF1B2340);
}

class AppText {
  static const _f = 'Inter';
  static const largeTitle = TextStyle(fontFamily: _f, fontSize: 34, fontWeight: FontWeight.w700, color: AppColors.text, height: 1.15);
  static const title2 = TextStyle(fontFamily: _f, fontSize: 22, fontWeight: FontWeight.w700, color: AppColors.text);
  static const title3 = TextStyle(fontFamily: _f, fontSize: 20, fontWeight: FontWeight.w600, color: AppColors.text);
  static const headline = TextStyle(fontFamily: _f, fontSize: 17, fontWeight: FontWeight.w600, color: AppColors.text);
  static const body = TextStyle(fontFamily: _f, fontSize: 17, fontWeight: FontWeight.w400, color: AppColors.text);
  static const callout = TextStyle(fontFamily: _f, fontSize: 16, fontWeight: FontWeight.w400, color: AppColors.text);
  static const subhead = TextStyle(fontFamily: _f, fontSize: 15, fontWeight: FontWeight.w400, color: AppColors.secondary);
  static const footnote = TextStyle(fontFamily: _f, fontSize: 13, fontWeight: FontWeight.w400, color: AppColors.secondary);
  static const caption = TextStyle(fontFamily: _f, fontSize: 12, fontWeight: FontWeight.w400, color: AppColors.secondary);
}

class AppSizes {
  static const cardRadius = 26.0;
  static const buttonRadius = 26.0;
  static const buttonHeight = 52.0;
  static const rowHeight = 52.0;
  static const page = 16.0;
}

ThemeData buildTheme() => ThemeData(
      useMaterial3: true,
      fontFamily: 'Inter',
      scaffoldBackgroundColor: AppColors.background,
      colorScheme: ColorScheme.fromSeed(
        seedColor: AppColors.accent,
        primary: AppColors.accent,
        surface: AppColors.background,
      ),
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      // The same slide-in transition on iOS and Android.
      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.android: CupertinoPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
      }),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: Color(0xFF1C1C1E),
        contentTextStyle: TextStyle(fontFamily: 'Inter', fontSize: 15, color: Colors.white),
      ),
    );
