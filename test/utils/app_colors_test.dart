import 'dart:math' as math;

import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/state/theme_mode_notifier.dart';
import 'package:speleoloc/utils/app_colors.dart';
import 'package:speleoloc/utils/app_theme.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  test('the light colours are the shades the screens used before the dark '
      'theme, so the light theme looks the same', () {
    final light = buildAppTheme(Brightness.light).extension<AppColors>()!;
    expect(light.mutedText, Colors.grey[600]);
    expect(light.secondaryText, Colors.grey[700]);
    expect(light.subtleFill, Colors.grey[200]);
    expect(light.highlightedRowBackground, const Color(0xFFF5F5F5));
    expect(light.hairline, Colors.grey[300]);
    for (final accent in [Colors.indigo, Colors.red.shade700, Colors.grey]) {
      expect(light.legible(accent), accent);
    }
  });

  test('dark text and lifted accents keep 4.5:1 on every dark surface the '
      'screens put them on', () {
    final theme = buildAppTheme(Brightness.dark);
    final scheme = theme.colorScheme;
    final colors = theme.extension<AppColors>()!;
    final surfaces = {
      'surface': scheme.surface,
      'surfaceContainerHigh': scheme.surfaceContainerHigh,
      'surfaceContainerHighest': scheme.surfaceContainerHighest,
      'highlightedRow': colors.highlightedRowBackground,
      'subtleFill': colors.subtleFill,
    };
    final texts = <String, Color>{
      'mutedText': colors.mutedText,
      'secondaryText': colors.secondaryText,
      // Every fixed accent a screen passes through legible().
      for (final (name, accent) in [
        ('red', Colors.red),
        ('red 700', Colors.red.shade700),
        ('red 800', Colors.red.shade800),
        ('green', Colors.green),
        ('green 800', Colors.green.shade800),
        ('grey 700', Colors.grey.shade700),
        ('orange', Colors.orange),
        ('teal', Colors.teal),
        ('blue', Colors.blue),
        ('indigo', Colors.indigo),
        ('deep purple', Colors.deepPurple),
        ('deep orange', Colors.deepOrange),
        ('brown', Colors.brown),
      ])
        name: colors.legible(accent),
    };
    final failures = [
      for (final s in surfaces.entries)
        for (final t in texts.entries)
          if (_contrast(t.value, s.value) < 4.5)
            '${t.key} on ${s.key}: '
                '${_contrast(t.value, s.value).toStringAsFixed(2)}',
    ];
    expect(failures, isEmpty);
  });

  test('the theme choice defaults to light and reads back what was stored', () {
    expect(themeModeFromId(null), ThemeMode.light);
    expect(themeModeFromId('no such mode'), ThemeMode.light);
    for (final mode in ThemeMode.values) {
      expect(themeModeFromId(mode.name), mode);
    }
  });

  test('the theme choice stays on this device', () {
    expect(ConfigKey.synced, isNot(contains(ConfigKey.themeMode)));
  });
}
