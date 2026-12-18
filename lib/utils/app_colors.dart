import 'dart:ui' show lerpDouble;

import 'package:speleoloc/material.dart';

/// The app's own colours that have no [ColorScheme] role, resolved per
/// theme brightness.
///
/// The light values are the exact shades the screens hard-coded before the
/// app had a dark theme, so the light theme looks the same as it always did.
/// The dark values come from the dark scheme, which keeps text at a
/// readable contrast on its surfaces.
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.mutedText,
    required this.secondaryText,
    required this.subtleFill,
    required this.highlightedRowBackground,
    required this.hairline,
    required this.accentLift,
  });

  /// Captions, counts and other text a reader can skip.
  final Color mutedText;

  /// Supporting text that is a step more prominent than [mutedText].
  final Color secondaryText;

  /// A quiet fill set off from the page: list group headers, table
  /// headings, the placeholder of an image still loading.
  final Color subtleFill;

  /// A row singled out in a list, such as a cave's entrance.
  final Color highlightedRowBackground;

  /// Thin separators between rows.
  final Color hairline;

  /// How far [legible] moves a fixed accent colour towards white.
  final double accentLift;

  static const AppColors light = AppColors(
    mutedText: Color(0xFF757575), // grey 600
    secondaryText: Color(0xFF616161), // grey 700
    subtleFill: Color(0xFFEEEEEE), // grey 200
    highlightedRowBackground: Color(0xFFF5F5F5), // grey 100
    hairline: Color(0xFFE0E0E0), // grey 300
    accentLift: 0,
  );

  factory AppColors.dark(ColorScheme scheme) => AppColors(
    mutedText: scheme.onSurfaceVariant,
    secondaryText: scheme.onSurfaceVariant,
    subtleFill: scheme.surfaceContainerHighest,
    highlightedRowBackground: scheme.surfaceContainerHigh,
    hairline: scheme.outlineVariant,
    // The 500–800 shades the screens use for status text and icons sit
    // under the 4.5:1 text contrast on a dark surface; mixed this far
    // towards white the darkest of them (indigo, deep purple, brown) clear
    // it on the highest surface container too.
    accentLift: 0.45,
  );

  /// The colours of the theme in [context]; the light ones where a theme
  /// was built without them, such as in a widget test.
  static AppColors of(BuildContext context) =>
      Theme.of(context).extension<AppColors>() ?? light;

  /// [accent], a fixed status or category colour, adjusted to stay readable
  /// as text or an icon on this theme's surfaces. Unchanged in light.
  Color legible(Color accent) =>
      accentLift == 0 ? accent : Color.lerp(accent, Colors.white, accentLift)!;

  @override
  AppColors copyWith({
    Color? mutedText,
    Color? secondaryText,
    Color? subtleFill,
    Color? highlightedRowBackground,
    Color? hairline,
    double? accentLift,
  }) => AppColors(
    mutedText: mutedText ?? this.mutedText,
    secondaryText: secondaryText ?? this.secondaryText,
    subtleFill: subtleFill ?? this.subtleFill,
    highlightedRowBackground:
        highlightedRowBackground ?? this.highlightedRowBackground,
    hairline: hairline ?? this.hairline,
    accentLift: accentLift ?? this.accentLift,
  );

  @override
  AppColors lerp(AppColors? other, double t) {
    if (other == null) return this;
    return AppColors(
      mutedText: Color.lerp(mutedText, other.mutedText, t)!,
      secondaryText: Color.lerp(secondaryText, other.secondaryText, t)!,
      subtleFill: Color.lerp(subtleFill, other.subtleFill, t)!,
      highlightedRowBackground: Color.lerp(
        highlightedRowBackground,
        other.highlightedRowBackground,
        t,
      )!,
      hairline: Color.lerp(hairline, other.hairline, t)!,
      accentLift: lerpDouble(accentLift, other.accentLift, t)!,
    );
  }
}
