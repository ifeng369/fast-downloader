import 'package:flutter/material.dart';

/// YunGet / Astryx design tokens for fast-downloader.
///
/// These mirror the shared-ui palette in YunGet while keeping the names
/// short enough to use from Flutter widgets. The values are copied from
/// `YunGet/shared-ui/.../AstryxPalette.kt` and `StandardSchemes.kt`.
class YunGetColors {
  YunGetColors._();

  // Light
  static const accentLight = Color(0xFF2156A3);
  static const onAccentLight = Color(0xFFFFFFFF);
  static const accentContainerLight = Color(0xFFE0EBFC);
  static const onAccentContainerLight = Color(0xFF133E7C);
  static const secondaryLight = Color(0xFF4E606F);
  static const secondaryContainerLight = Color(0xFFEDF2F5);
  static const successLight = Color(0xFF176946);
  static const successContainerLight = Color(0xFFE4F7E9);
  static const errorLight = Color(0xFFB32637);
  static const errorContainerLight = Color(0xFFFDE8EB);
  static const backgroundLight = Color(0xFFF3F5F8);
  static const onBackgroundLight = Color(0xFF0A1317);
  static const surfaceLight = Color(0xFFFFFFFF);
  static const onSurfaceLight = Color(0xFF0A1317);
  static const surfaceVariantLight = Color(0xFFE7EDF1);
  static const onSurfaceVariantLight = Color(0xFF4E606F);
  static const outlineLight = Color(0xFF8A99A6);
  static const outlineVariantLight = Color(0xFFD8E0E6);
  static const scrimLight = Color(0x66011228);

  // Dark
  static const accentDark = Color(0xFFA9C9FF);
  static const onAccentDark = Color(0xFF102A51);
  static const accentContainerDark = Color(0xFF203D65);
  static const onAccentContainerDark = Color(0xFFD8E7FC);
  static const secondaryDark = Color(0xFFAAAFB5);
  static const secondaryContainerDark = Color(0xFF2C3035);
  static const successDark = Color(0xFF8DD4A7);
  static const successContainerDark = Color(0xFF203D2B);
  static const errorDark = Color(0xFFFFABB5);
  static const errorContainerDark = Color(0xFF5E101B);
  static const backgroundDark = Color(0xFF11161E);
  static const onBackgroundDark = Color(0xFFDFE2E5);
  static const surfaceDark = Color(0xFF1B2430);
  static const onSurfaceDark = Color(0xFFDFE2E5);
  static const surfaceVariantDark = Color(0xFF34373B);
  static const onSurfaceVariantDark = Color(0xFFAAAFB5);
  static const outlineDark = Color(0xFF6F747C);
  static const outlineVariantDark = Color(0xFF41454B);
  static const scrimDark = Color(0x99000000);

  static Color accent(bool dark) => dark ? accentDark : accentLight;
  static Color onAccent(bool dark) => dark ? onAccentDark : onAccentLight;
  static Color accentContainer(bool dark) =>
      dark ? accentContainerDark : accentContainerLight;
  static Color onAccentContainer(bool dark) =>
      dark ? onAccentContainerDark : onAccentContainerLight;
  static Color background(bool dark) => dark ? backgroundDark : backgroundLight;
  static Color surface(bool dark) => dark ? surfaceDark : surfaceLight;
  static Color onSurface(bool dark) => dark ? onSurfaceDark : onSurfaceLight;
  static Color surfaceVariant(bool dark) =>
      dark ? surfaceVariantDark : surfaceVariantLight;
  static Color onSurfaceVariant(bool dark) =>
      dark ? onSurfaceVariantDark : onSurfaceVariantLight;
  static Color outline(bool dark) => dark ? outlineDark : outlineLight;
  static Color outlineVariant(bool dark) =>
      dark ? outlineVariantDark : outlineVariantLight;
  static Color success(bool dark) => dark ? successDark : successLight;
  static Color successContainer(bool dark) =>
      dark ? successContainerDark : successContainerLight;
  static Color error(bool dark) => dark ? errorDark : errorLight;
  static Color errorContainer(bool dark) =>
      dark ? errorContainerDark : errorContainerLight;
}

/// YunGet shape tokens. Most surfaces use small 4-8px radii; pills are limited
/// to compact status chips.
class YunGetRadii {
  YunGetRadii._();
  static const double xs = 4;
  static const double sm = 6;
  static const double md = 8;
  static const double lg = 12;
  static const double xl = 16;
  static const double pill = 999;
}

/// YunGet spacing tokens.
class YunGetSpacing {
  YunGetSpacing._();
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
}

/// Adaptive navigation breakpoint copied from YunGet WindowLayout.
bool usesNavigationRail(double width, double height) =>
    width >= 600 && height >= 360;