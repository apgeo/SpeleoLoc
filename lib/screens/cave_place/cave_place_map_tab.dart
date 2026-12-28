import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:path_provider/path_provider.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/raster_map_place_selector.dart';
import 'package:speleoloc/services/silexgis/silexgis_map_pin_rule.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/raster_map/raster_map_pins_gate.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';
import 'package:speleoloc/widgets/raster_map_place_point_editor.dart';

/// Renders the "Raster maps" tab content for a single [RasterMap] in
/// [CavePlacePage]. Owns its own image-path and definitions caches so the
/// parent page doesn't have to juggle per-raster-map state.
///
/// The widget:
///   1. Resolves the on-disk path of [rasterMap]'s image file.
///   2. Loads the list of cave-place-to-raster-map definitions.
///   3. Displays either a plain [Image] (default) or the interactive
///      [RasterMapPlacePointEditor] depending on [useInteractiveEditor].
///   4. Offers an edit-location button that opens
///      [RasterMapPlaceSelectorPage] for the given [cavePlaceUuid].
///
/// When [cavePlaceUuid] is `null` the caller is responsible for saving the
/// cave-place first; [onSaveRequired] is invoked and must return the newly
/// created cave-place id (or `null` to abort).
class CavePlaceMapTab extends ConsumerStatefulWidget {
  const CavePlaceMapTab({
    super.key,
    required this.caveUuid,
    required this.cavePlaceUuid,
    required this.rasterMap,
    required this.onSaveRequired,
    this.useInteractiveEditor = false,
  });

  final Uuid caveUuid;
  final Uuid? cavePlaceUuid;
  final RasterMap rasterMap;

  /// Called when the user taps "define place" while no cave-place exists yet.
  /// Must return the id of the newly saved cave-place, or `null` to abort.
  final Future<Uuid?> Function() onSaveRequired;

  /// Toggle: show the interactive [RasterMapPlacePointEditor] (readonly)
  /// instead of a plain [Image] in the tab body.
  final bool useInteractiveEditor;

  @override
  ConsumerState<CavePlaceMapTab> createState() => _CavePlaceMapTabState();
}

class _CavePlaceMapTabState extends ConsumerState<CavePlaceMapTab> {
  Future<String>? _imagePathFuture;
  Future<List<CavePlaceWithDefinition>>? _definitionsFuture;
  StreamSubscription<void>? _definitionChangesSub;

  static final _log = AppLogger.of('CavePlaceMapTab');

  @override
  void initState() {
    super.initState();
    _imagePathFuture = _resolveImagePath(widget.rasterMap.fileName);
    _definitionsFuture = _loadDefinitions();
    // The place selector stores a point tapped last only once it is gone,
    // and that point can still be undone from here.
    _definitionChangesSub = ref
        .read(definitionRepositoryProvider)
        .watchDefinitionChanges()
        .listen((_) => _invalidateDefinitions());
  }

  @override
  void dispose() {
    unawaited(_definitionChangesSub?.cancel());
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant CavePlaceMapTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rasterMap.uuid != widget.rasterMap.uuid ||
        oldWidget.rasterMap.fileName != widget.rasterMap.fileName) {
      _imagePathFuture = _resolveImagePath(widget.rasterMap.fileName);
      _definitionsFuture = _loadDefinitions();
    }
  }

  Future<String> _resolveImagePath(String fileName) async {
    final directory = await getApplicationDocumentsDirectory();
    return '${directory.path}/$fileName';
  }

  Future<List<CavePlaceWithDefinition>> _loadDefinitions() {
    return ref
        .read(rasterMapRepositoryProvider)
        .getCavePlacesWithDefinitionsForRasterMap(
          widget.caveUuid,
          widget.rasterMap.uuid,
        );
  }

  void _invalidateDefinitions() {
    if (!mounted) return;
    setState(() {
      _definitionsFuture = _loadDefinitions();
    });
  }

  /// Set while the place selector is being prepared or is open: a second tap
  /// would otherwise save a new place twice or stack a second selector.
  bool _defining = false;

  Future<void> _definePlace() async {
    if (_defining) return;
    _defining = true;
    try {
      await _openPlaceSelector();
    } finally {
      _defining = false;
    }
  }

  Future<void> _openPlaceSelector() async {
    final rm = widget.rasterMap;
    final picture = await ref.read(rasterMapPictureProvider(rm.uuid).future);
    if (!SilexgisMapPinRule.pinsPlaceable(picture?.heldAs)) {
      SnackBarService.showWarning(LocServ.inst.t('raster_map_reduced_picture'));
      return;
    }
    if (!mounted) return;
    _log.fine('_definePlace rasterMapUuid=${rm.uuid}');

    var cavePlaceUuid = widget.cavePlaceUuid;
    if (cavePlaceUuid == null) {
      cavePlaceUuid = await widget.onSaveRequired();
      if (cavePlaceUuid == null) return;
    }

    _log.fine(
      'Opening place selector for cavePlaceUuid=$cavePlaceUuid rasterMapUuid=${rm.uuid}',
    );
    final existing = await ref
        .read(definitionRepositoryProvider)
        .findDefinition(cavePlaceUuid, rm.uuid);
    final cavePlacesWithDefs = await ref
        .read(rasterMapRepositoryProvider)
        .getCavePlacesWithDefinitionsForRasterMap(widget.caveUuid, rm.uuid);

    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => RasterMapPlaceSelectorPage(
          // Force rebuild when cavePlaceUuid or rasterMap changes.
          key: ValueKey(
            'place_selector_widget_${cavePlaceUuid}_${rm.uuid}_${Random().nextInt(100000000)}',
          ),
          rasterMap: rm,
          cavePlaceUuid: cavePlaceUuid!,
          cavePlacesWithDefinitions: cavePlacesWithDefs,
          existingDefinition: existing,
        ),
      ),
    );

    _invalidateDefinitions();
  }

  Widget _buildImage() {
    return FutureBuilder<String>(
      future: _imagePathFuture,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(child: Text(LocServ.inst.t('error')));
        }
        if (snapshot.connectionState != ConnectionState.done ||
            !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final file = File(snapshot.data!);
        if (!file.existsSync()) {
          return Text(LocServ.inst.t('image_not_found'));
        }
        return FutureBuilder<List<CavePlaceWithDefinition>>(
          future: _definitionsFuture,
          builder: (context, defsSnap) {
            if (!defsSnap.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final defs = defsSnap.data!;
            if (widget.useInteractiveEditor) {
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8.0),
                child: SizedBox(
                  height: 300,
                  child: RasterMapPinsGate(
                    rasterMapUuid: widget.rasterMap.uuid,
                    picture: FileImage(file),
                    places: defs,
                    builder: (context, places, _) => RasterMapPlacePointEditor(
                      controller: RasterMapPlacePointEditorController(
                        showLegend: false,
                        showZoomControls: false,
                        gestureZoomEnabled: false,
                      ),
                      imageFile: file,
                      cavePlacesWithDefinitions: places,
                      isReadonly: true,
                      debugUi: false,
                    ),
                  ),
                ),
              );
            }
            // Legacy rendering: plain Image widget.
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8.0),
              child: SizedBox(
                height: 300,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Image.file(
                    file,
                    fit: BoxFit.contain,
                    width: double.infinity,
                    height: double.infinity,
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: Stack(
            children: [
              GestureDetector(onTap: _definePlace, child: _buildImage()),
              Positioned(
                left: 4,
                top: 4,
                child: Opacity(
                  opacity: 0.65,
                  child: Container(
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primary,
                      shape: BoxShape.circle,
                    ),
                    child: IconButton(
                      onPressed: _definePlace,
                      icon: const Icon(
                        Icons.edit_location_alt,
                        color: Colors.white,
                      ),
                      tooltip: LocServ.inst.t('define_place_on_map'),
                      iconSize: 20,
                      padding: const EdgeInsets.all(6),
                      constraints: const BoxConstraints(),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
