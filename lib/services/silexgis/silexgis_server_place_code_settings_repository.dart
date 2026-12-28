import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/services/current_user_service.dart';

/// The place-code settings a server's sync set carried on the last read.
class SilexgisServerPlaceCodeSettings {
  const SilexgisServerPlaceCodeSettings({
    required this.setId,
    required this.rows,
  });

  /// The set they were read from. A profile that has since chosen another set
  /// has not yet read that one's.
  final String setId;

  /// The place-code configuration rows the document held, keyed by title and
  /// kept as the server sent them. Empty when it held none.
  final Map<String, Object?> rows;
}

/// Remembers, per server profile, the place-code part of the settings
/// document its sync set carried, so this device can tell the caver when its
/// own settings differ from the ones the club keeps.
///
/// Only the configuration rows that decide codes are kept: the server stores
/// the document verbatim and forms no opinion of it, so anything else in it
/// is someone else's business. Nothing here is ever applied to this device's
/// settings.
class SilexgisServerPlaceCodeSettingsRepository {
  const SilexgisServerPlaceCodeSettingsRepository(this._configs);

  final IConfigurationRepository _configs;

  /// Records [settings], the whole document a page of [setId] carried.
  Future<void> record(
    String profileUuid,
    String setId,
    Map<String, Object?> settings,
  ) async {
    final all = await _configs.readJson(
      ConfigKey.silexgisServerPlaceCodeSettings,
    );
    all[profileUuid] = <String, Object?>{
      'setId': setId,
      'settings': <String, Object?>{
        for (final key in ConfigKey.synced)
          if (settings.containsKey(key)) key: settings[key],
      },
    };
    await _configs.writeJson(ConfigKey.silexgisServerPlaceCodeSettings, all);
  }

  Future<SilexgisServerPlaceCodeSettings?> read(String profileUuid) async {
    final all = await _configs.readJson(
      ConfigKey.silexgisServerPlaceCodeSettings,
    );
    final entry = all[profileUuid];
    if (entry is! Map) return null;
    final setId = entry['setId'];
    final rows = entry['settings'];
    if (setId is! String) return null;
    return SilexgisServerPlaceCodeSettings(
      setId: setId,
      rows: rows is Map
          ? Map<String, Object?>.from(rows)
          : const <String, Object?>{},
    );
  }
}
