import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/services/map/map_mbtiles_config.dart';
import 'package:speleoloc/services/map/mbtiles_registry.dart';
import 'package:speleoloc/services/map/tile_layer_sources.dart';
import 'package:speleoloc/utils/constants.dart';

/// Deletes an imported MBTiles file together with every setting that
/// names it: its base/overlay role and the map screen's layer choice. A
/// later import under the same name then starts from the defaults instead
/// of silently reviving the old choice.
class MbTilesDeletionService {
  MbTilesDeletionService({
    required MbTilesRegistry registry,
    required IConfigurationRepository configRepository,
  }) : _registry = registry,
       _config = configRepository;

  final MbTilesRegistry _registry;
  final IConfigurationRepository _config;

  /// The file goes first: when it cannot be removed, the settings still
  /// match what is on disk.
  Future<void> delete(String fileName) async {
    await _registry.delete(fileName);
    await _forgetRole(fileName);
    await _forgetLayerChoice(fileName);
  }

  Future<void> _forgetRole(String fileName) async {
    final config = MapMbTilesConfig.fromJson(
      await _config.readJson(
        mapMbtilesConfigKey,
        defaults: () => <String, dynamic>{},
      ),
    );
    if (!config.roles.containsKey(fileName)) return;
    await _config.writeJson(
      mapMbtilesConfigKey,
      config.withoutRole(fileName).toJson(),
    );
  }

  Future<void> _forgetLayerChoice(String fileName) async {
    final prefs = await _config.readJson(
      mapScreenPrefsKey,
      defaults: () => <String, dynamic>{},
    );
    var changed = false;
    if (prefs['base'] == mbTilesBaseLayerId(fileName)) {
      prefs['base'] = builtInTileSourcesDefaultId;
      changed = true;
    }
    final overlays = prefs['overlays'];
    if (overlays is List && overlays.contains(fileName)) {
      prefs['overlays'] = [
        for (final o in overlays)
          if (o != fileName) o,
      ];
      changed = true;
    }
    if (changed) await _config.writeJson(mapScreenPrefsKey, prefs);
  }
}
