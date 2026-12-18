import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/current_user_service.dart';

/// The light theme is what the app always showed, so it stays the choice
/// until the caver picks another, and is what an unreadable value falls
/// back to.
const ThemeMode defaultThemeMode = ThemeMode.light;

/// Parses a stored [ThemeMode.name].
ThemeMode themeModeFromId(String? id) =>
    ThemeMode.values.asNameMap()[id] ?? defaultThemeMode;

/// The appearance chosen on this device, backed by the `configurations`
/// table. Never synced: the right theme depends on where this phone is
/// used, not on the team's data.
class ThemeModeNotifier extends AsyncNotifier<ThemeMode> {
  @override
  Future<ThemeMode> build() async {
    final raw = await ref
        .watch(configurationRepositoryProvider)
        .readString(ConfigKey.themeMode);
    return themeModeFromId(raw);
  }

  Future<void> set(ThemeMode mode) async {
    state = AsyncData(mode);
    await ref
        .read(configurationRepositoryProvider)
        .writeString(ConfigKey.themeMode, mode.name);
  }
}

final themeModeProvider = AsyncNotifierProvider<ThemeModeNotifier, ThemeMode>(
  ThemeModeNotifier.new,
);

/// The current choice; [defaultThemeMode] while the first read is in
/// flight or when it failed. Watches the provider, so callers rebuild on
/// change.
ThemeMode watchThemeMode(WidgetRef ref) =>
    ref.watch(themeModeProvider).valueOrNull ?? defaultThemeMode;
