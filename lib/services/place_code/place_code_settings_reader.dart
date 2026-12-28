import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/place_code/place_code_service.dart';
import 'package:speleoloc/services/place_code/place_code_settings.dart';

/// Reads this device's own place-code settings.
class PlaceCodeSettingsReader {
  const PlaceCodeSettingsReader(this._configs, this._placeCodes);

  final IConfigurationRepository _configs;
  final PlaceCodeService _placeCodes;

  Future<PlaceCodeSettings> read() async {
    final rows = <String, Object?>{};
    for (final key in ConfigKey.synced) {
      final value = await _configs.readString(key);
      if (value != null) rows[key] = value;
    }
    return PlaceCodeSettings.fromTitled(rows);
  }

  /// The rules the active strategy applies to a key it has no stored value
  /// for.
  Future<Map<String, Object?>> activeStrategyDefaults() async =>
      Map<String, Object?>.from(
        (await _placeCodes.activeStrategy()).defaultConfig,
      );
}
