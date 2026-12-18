import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/state/theme_mode_notifier.dart';
import 'package:speleoloc/utils/localization.dart';

/// The app theme picker: follow the system, light or dark. The whole app
/// switches as soon as a value is picked.
class ThemeModeTile extends ConsumerWidget {
  const ThemeModeTile({super.key});

  static String labelKey(ThemeMode mode) => switch (mode) {
    ThemeMode.system => 'app_theme_system',
    ThemeMode.light => 'app_theme_light',
    ThemeMode.dark => 'app_theme_dark',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = LocServ.inst;
    return ListTile(
      title: Text(loc.t('app_theme')),
      trailing: DropdownButton<ThemeMode>(
        value: watchThemeMode(ref),
        items: [
          for (final mode in ThemeMode.values)
            DropdownMenuItem(value: mode, child: Text(loc.t(labelKey(mode)))),
        ],
        onChanged: (mode) {
          if (mode == null) return;
          unawaited(ref.read(themeModeProvider.notifier).set(mode));
        },
      ),
    );
  }
}
