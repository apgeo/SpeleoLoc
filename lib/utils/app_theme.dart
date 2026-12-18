import 'package:speleoloc/material.dart';
import 'package:speleoloc/utils/app_colors.dart';
import 'package:speleoloc/utils/constants.dart';

/// The app's theme for [brightness]. Light and dark grow from the same seed
/// colour, so the dark theme is the same app with the lights off rather than
/// a second palette to keep in step.
ThemeData buildAppTheme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(
    seedColor: primaryColor,
    brightness: brightness,
  );
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    extensions: [
      brightness == Brightness.dark ? AppColors.dark(scheme) : AppColors.light,
    ],
  );
}
