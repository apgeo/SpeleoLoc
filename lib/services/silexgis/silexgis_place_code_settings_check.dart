import 'package:speleoloc/services/place_code/place_code_settings.dart';
import 'package:speleoloc/services/place_code/place_code_settings_comparison.dart';
import 'package:speleoloc/services/place_code/place_code_settings_reader.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_server_place_code_settings_repository.dart';

/// A server whose sync set keeps place-code settings that differ from this
/// device's.
class SilexgisPlaceCodeMismatch {
  const SilexgisPlaceCodeMismatch({
    required this.profileUuid,
    required this.serverName,
    required this.differences,
  });

  final String profileUuid;
  final String serverName;

  /// In each, `theirs` is the server's value and `own` this device's.
  final List<PlaceCodeSettingDifference> differences;
}

/// Compares this device's place-code settings with the ones each server's
/// sync set carried on the last read.
///
/// It only tells. Two phones that code places from different settings make
/// codes that do not fit together, but which of the two is right is for the
/// club to say, so nothing is changed on either side.
class SilexgisPlaceCodeSettingsCheck {
  const SilexgisPlaceCodeSettingsCheck({
    required SilexgisProfileRepository profiles,
    required SilexgisServerPlaceCodeSettingsRepository serverSettings,
    required PlaceCodeSettingsReader own,
  }) : _profiles = profiles,
       _serverSettings = serverSettings,
       _own = own;

  final SilexgisProfileRepository _profiles;
  final SilexgisServerPlaceCodeSettingsRepository _serverSettings;
  final PlaceCodeSettingsReader _own;

  /// Every server with a difference. A server not read yet, read for a set
  /// the profile no longer carries, or whose set keeps no place-code settings
  /// has nothing to compare and is left out.
  Future<List<SilexgisPlaceCodeMismatch>> mismatches() async {
    final found = <SilexgisPlaceCodeMismatch>[];
    PlaceCodeSettings? own;
    Map<String, Object?>? defaults;
    for (final profile in await _profiles.list()) {
      final setId = profile.syncSetId;
      if (setId == null) continue;
      final stored = await _serverSettings.read(profile.profileUuid);
      if (stored == null || stored.setId != setId) continue;
      if (!PlaceCodeSettings.presentIn(stored.rows)) continue;
      own ??= await _own.read();
      defaults ??= await _own.activeStrategyDefaults();
      final differences = comparePlaceCodeSettings(
        PlaceCodeSettings.fromTitled(stored.rows),
        own,
        strategyDefaults: defaults,
      );
      if (differences.isEmpty) continue;
      found.add(
        SilexgisPlaceCodeMismatch(
          profileUuid: profile.profileUuid,
          serverName: profile.displayName,
          differences: differences,
        ),
      );
    }
    return found;
  }
}
