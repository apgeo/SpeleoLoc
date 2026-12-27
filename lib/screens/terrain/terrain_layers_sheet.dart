import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:speleoloc/screens/terrain/terrain_layers_controller.dart';
import 'package:speleoloc/services/cave_geometry/cave_placement.dart';
import 'package:speleoloc/services/map/map_mbtiles_config.dart';
import 'package:speleoloc/services/protected_caves/cave_guard.dart';
import 'package:speleoloc/services/terrain/areas/terrain_tile_source.dart';
import 'package:speleoloc/services/terrain_scene/own_map.dart';
import 'package:speleoloc/utils/app_colors.dart';
import 'package:speleoloc/utils/localization.dart';

/// Opens the choice of what lies on the 3D ground. [spot] is what the view is
/// about.
Future<void> showTerrainLayers(
  BuildContext context,
  TerrainLayersController layers, {
  WorldPoint? spot,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  constraints: BoxConstraints(
    maxWidth: 640,
    maxHeight: MediaQuery.sizeOf(context).height * 0.75,
  ),
  builder: (_) => SafeArea(
    top: false,
    child: TerrainLayersPanel(layers: layers, spot: spot),
  ),
);

/// What lies on the 3D ground: its shading, one of the caver's own maps or an
/// online one, and the entrances of other caves.
class TerrainLayersPanel extends StatelessWidget {
  const TerrainLayersPanel({super.key, required this.layers, this.spot});

  final TerrainLayersController layers;
  final WorldPoint? spot;

  bool _covers(GeoBounds file) {
    final spot = this.spot;
    return spot == null ||
        spot.longitude >= file.west &&
            spot.longitude <= file.east &&
            spot.latitude >= file.south &&
            spot.latitude <= file.north;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: layers,
    builder: (context, _) {
      final loc = LocServ.inst;
      final quiet = TextStyle(
        color: AppColors.of(context).mutedText,
        fontSize: 13,
      );
      Widget heading(String key) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Text(loc.t(key), style: Theme.of(context).textTheme.titleSmall),
      );
      Widget text(
        String key, {
        Map<String, String>? params,
        bool isWarning = false,
      }) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Text(
          loc.t(key, params),
          style: isWarning
              ? const TextStyle(fontWeight: FontWeight.bold)
              : quiet,
        ),
      );
      return ListView(
        shrinkWrap: true,
        children: [
          SwitchListTile(
            title: Text(loc.t('terrain_layers_others')),
            value: layers.showOthers,
            onChanged: layers.setShowOthers,
          ),
          const Divider(),
          RadioGroup<String>(
            groupValue: layers.shownId,
            onChanged: (id) => unawaited(
              layers.choose(id ?? TerrainLayersController.shadingId),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                heading('terrain_layers_ground'),
                RadioListTile<String>(
                  dense: true,
                  value: TerrainLayersController.shadingId,
                  title: Text(loc.t('terrain_layers_shading')),
                  // Shown in place of a withheld map it can be chosen for
                  // good, though it is marked already.
                  toggleable: layers.shownId != layers.chosenId,
                ),
                heading('terrain_layers_own'),
                if (layers.ownMapsLack case final lack?)
                  text(
                    switch (lack) {
                      OwnMapsLack.noFiles => 'terrain_layers_own_none',
                      OwnMapsLack.notLoaded => 'terrain_layers_own_off',
                      OwnMapsLack.onlyVector => 'terrain_layers_own_vector',
                    },
                    params: {'setting': loc.t('map_mbtiles_auto_load')},
                  ),
                for (final file in layers.ownMaps)
                  RadioListTile<String>(
                    dense: true,
                    value: mbTilesBaseLayerId(file.fileName),
                    title: Text(file.displayName),
                    subtitle: _covers(OwnMap.boundsOf(file.metadata))
                        ? null
                        : Text(loc.t('terrain_layers_not_here')),
                  ),
                heading('terrain_layers_online'),
                text('terrain_layers_online_text'),
                if (layers.guard != CaveGuard.none)
                  text(
                    layers.guard == CaveGuard.protected
                        ? 'terrain_layers_online_protected'
                        : 'terrain_layers_online_unknown',
                    isWarning: true,
                  ),
                for (final source in layers.onlineMaps)
                  RadioListTile<String>(
                    dense: true,
                    value: source.id,
                    title: Text(source.name),
                    subtitle: Text(loc.t('terrain_layers_online_only')),
                    secondary: const Icon(Icons.wifi, size: 18),
                  ),
              ],
            ),
          ),
        ],
      );
    },
  );
}
