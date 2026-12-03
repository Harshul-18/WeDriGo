// Colours, text styles and shapes. One design for iOS and Android.

import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

class AppColors {
  static const background = Color(0xFFFFFFFF);
  static const card = Color(0xFFFFFFFF);

  /// Bottom tab bar (light grey; grey labels on it stay above 4.5:1).
  static const tabBar = Color(0xFFF1F1F4);

  /// Thin edge that keeps white cards visible on the white page.
  static const cardBorder = Color(0xFFE3E3E8);
  static const text = Color(0xFF000000);

  /// #3C3C43 at 77 %: 5.1:1 on the page, 4.7:1 on grey pills (60 % was
  /// only 3.3:1, too faint for small text read outdoors).
  static const secondary = Color(0xC43C3C43);

  /// #3C3C43 at 29 %.
  static const separator = Color(0x4A3C3C43);

  /// Light grey for segmented-control tracks and picker pills.
  static const fill = Color(0x1F767680);

  /// Near-black: no blue anywhere. Links, checkmarks, selected items and
  /// primary buttons use it (17:1 on white).
  static const accent = Color(0xFF1C1C1E);
  static const accentTint = Color(0x1F1C1C1E);

  // Status colours: only for Go, Delay and No-Go (and matching states).
  static const go = Color(0xFF34C759);
  static const delay = Color(0xFFFF9500);
  static const noGo = Color(0xFFFF3B30);
  static const grey = Color(0xFF8E8E93);

  // Deep status tones for large coloured surfaces with white text, read
  // outdoors: each is at least 6:1 against white (the light tones above are
  // only 2.2:1). Same hue meanings as go, delay, noGo and grey.
  static const goStrong = Color(0xFF17723A);
  static const delayStrong = Color(0xFF9A4D00);
  static const noGoStrong = Color(0xFFB8261E);
  static const greyStrong = Color(0xFF5B5B63);

  // Glare-proof status colours (strong light, reflections): a vivid fill
  // with black text on it (8.3:1 to 14:1), and a true hue for icons on
  // white (3.4:1 to 7.4:1; icons need 3:1). Orange, not brown.
  static const goFill = Color(0xFF6FD889);
  static const goIcon = Color(0xFF178A3A);
  static const delayFill = Color(0xFFFFA43A);
  static const delayIcon = Color(0xFFE06A00);
  static const noGoFill = Color(0xFFFF7A6E);
  static const noGoIcon = Color(0xFFD3241A);
  static const greyFill = Color(0xFFD3D3DA);
  static const greyIcon = Color(0xFF55555C);

  // Light tints of the same hues for cards that explain a status.
  static const goTint = Color(0xFFE7F4EA);
  static const delayTint = Color(0xFFFDF0E1);
  static const noGoTint = Color(0xFFFCE9E7);
  static const greyTint = Color(0xFFEFEFF2);

  /// Yellow warning: a limit breaks near the planned work.
  static const warning = Color(0xFFFFCC00);
  static const warningText = Color(0xFF7A5C00);

  /// Blue staffing notice: a second technician is needed. Not weather, so
  /// never yellow, green, amber or red.
  static const staffing = Color(0xFF2F6FED);
  static const staffingTint = Color(0xFFE8F0FE);
  static const staffingText = Color(0xFF1A4BB0);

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

/// Digits that keep their width, so times do not jitter when they change.
const List<FontFeature> tabularFigures = [FontFeature.tabularFigures()];

class AppSizes {
  static const cardRadius = 26.0;
  static const buttonRadius = 26.0;
  static const buttonHeight = 52.0;
  static const rowHeight = 52.0;
  static const page = 16.0;

  /// Smallest touch target (Material: 48 dp).
  static const touch = 48.0;
}

ThemeData buildTheme() => ThemeData(
      useMaterial3: true,
      fontFamily: 'Inter',
      scaffoldBackgroundColor: AppColors.background,
      // Monochrome, so built-in widgets (calendar, dropdowns, buttons)
      // carry no blue tint.
      colorScheme: ColorScheme.fromSeed(
        seedColor: AppColors.accent,
        dynamicSchemeVariant: DynamicSchemeVariant.monochrome,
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
