import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/providers/terrain_area_providers.dart';
import 'package:speleoloc/screens/cave_map/cave_map_controller.dart';
import 'package:speleoloc/screens/cave_map/cave_map_layers_controller.dart';
import 'package:speleoloc/screens/terrain/terrain_rectangle_bar.dart';
import 'package:speleoloc/screens/terrain/terrain_rectangle_layer.dart';
import 'package:speleoloc/screens/terrain/terrain_selection_bar.dart';
import 'package:speleoloc/screens/terrain/terrain_squares_layer.dart';
import 'package:speleoloc/services/cave_geometry/cave_placement.dart';
import 'package:speleoloc/services/terrain/areas/drawn_ground.dart';
import 'package:speleoloc/services/terrain/areas/ground_wish.dart';
import 'package:speleoloc/services/terrain/areas/offered_grounds.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/areas/terrain_grid.dart';
import 'package:speleoloc/services/terrain/areas/terrain_rectangle.dart';
import 'package:speleoloc/services/terrain/convert/fine_ground_part.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/state/ground_wish_notifier.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/load_error_view.dart';
import 'package:speleoloc/widgets/terrain_areas/terrain_download_dialog.dart';
import 'package:speleoloc/widgets/terrain_areas/terrain_downloads_card.dart';

/// The surface map with the squares ground is downloaded in, to choose some
/// and download them, or to draw a rectangle that gets finer ground.
///
/// That rectangle is always the caver's own. None is ever proposed, least of
/// all around a cave: the ground service sees where it lies.
///
/// It shows the map layers chosen on the surface map and changes nothing
/// about them. Without any map picture the squares and the cave entrances
/// still show where is where.
class TerrainAreaPickerPage extends ConsumerStatefulWidget {
  const TerrainAreaPickerPage({super.key, this.lookAt});

  /// Where the map opens; around all the cave entrances when null.
  final WorldPoint? lookAt;

  @override
  ConsumerState<TerrainAreaPickerPage> createState() =>
      _TerrainAreaPickerPageState();
}

class _TerrainAreaPickerPageState extends ConsumerState<TerrainAreaPickerPage> {
  static final _log = AppLogger.of('TerrainAreaPickerPage');

  /// The middle of Romania, for a register without any place yet.
  static const LatLng _fallbackCenter = LatLng(45.9432, 24.9668);

  final MapController _map = MapController();
  late final CaveMapController _places;
  late final CaveMapLayersController _layers;

  final Set<GroundTileId> _selected = {};

  /// Whether the caver is choosing where to get finer ground, and not squares.
  bool _choosingFiner = false;

  /// The next finger on the map draws the rectangle.
  bool _drawing = false;
  TerrainRectangle? _rectangle;
  bool _loaded = false;
  bool _loadFailed = false;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    _places = CaveMapController(
      placeRepository: ref.read(cavePlaceRepositoryProvider),
      caveRepository: ref.read(caveRepositoryProvider),
    );
    final registry = ref.read(mbTilesRegistryProvider);
    _layers = CaveMapLayersController(
      configRepository: ref.read(configurationRepositoryProvider),
      scanMbTiles: registry.scan,
      mbTilesChanges: registry.changes,
    )..addListener(_onLayersChanged);
    unawaited(_load());
  }

  @override
  void dispose() {
    _layers
      ..removeListener(_onLayersChanged)
      ..dispose();
    _places.dispose();
    _map.dispose();
    super.dispose();
  }

  void _onLayersChanged() {
    final scheduler = SchedulerBinding.instance;
    if (scheduler.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      // A map picture that failed before says so again while the map is
      // being built.
      scheduler.addPostFrameCallback((_) => _onLayersChanged());
      return;
    }
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    try {
      try {
        _layers.tileCache = await ref.read(tileDiskCacheProvider.future);
      } catch (e, st) {
        // No cache folder only means that online tiles are not kept.
        _log.warning('Tile cache unavailable', e, st);
      }
      await _layers.load();
      await _places.loadItems();
      if (mounted) setState(() => _loaded = true);
    } catch (e, st) {
      _log.severe('Failed to load the terrain area map', e, st);
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  void _onTap(TapPosition _, LatLng point) {
    if (_choosingFiner) return;
    if (_map.camera.zoom < TerrainSquaresLayer.gridZoom) {
      _map.move(point, TerrainSquaresLayer.gridZoom + 1);
      return;
    }
    final cell = TerrainGrid.cellAt(point.latitude, point.longitude);
    if (cell == null) return;
    // Already on its way.
    if (ref.read(terrainAreaDownloadsProvider).of(cell)?.isPending ?? false) {
      return;
    }
    setState(() {
      if (!_selected.remove(cell)) _selected.add(cell);
    });
  }

  Future<void> _download(Set<GroundTileId> cells, {GroundWish? wish}) async {
    if (_asking) return;
    _asking = true;
    try {
      final started = await offerTerrainDownload(
        context,
        ref,
        cells,
        wish: wish,
      );
      if (started != null && mounted) {
        setState(() => _selected.removeAll(started));
      }
    } finally {
      _asking = false;
    }
  }

  void _drawFiner() => setState(() {
    _choosingFiner = _drawing = true;
    _rectangle = null;
  });

  void _endFiner() => setState(() {
    _choosingFiner = _drawing = false;
    _rectangle = null;
  });

  Future<void> _downloadFiner(TerrainRectangleNeeds needs) async {
    if (_asking) return;
    _asking = true;
    try {
      final started = await offerTerrainDownload(
        context,
        ref,
        needs.squares,
        parts: needs.parts,
        // Finer ground lies on this source's squares only.
        wish: GroundWish.mapterhorn,
      );
      if (started != null && mounted) _endFiner();
    } finally {
      _asking = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(LocServ.inst.t('terrain_picker_title'))),
      body: _loadFailed
          ? LoadErrorView(
              message: LocServ.inst.t('map_load_failed'),
              onRetry: () {
                setState(() => _loadFailed = false);
                unawaited(_load());
              },
            )
          : !_loaded
          ? const Center(child: CircularProgressIndicator())
          : _content(context),
    );
  }

  Widget _content(BuildContext context) {
    final areas =
        ref.watch(terrainAreasProvider).valueOrNull ?? const <TerrainArea>[];
    final grounds =
        ref.watch(offeredGroundsProvider).valueOrNull ?? OfferedGrounds.unknown;
    final onPhone = {
      for (final cell in {
        for (final area in areas)
          if (area.isUsableCell) area.key.cell,
      })
        cell: _signOf(areas.drawnAt(cell)!, grounds),
    };
    final drawnSources = {
      for (final cell in onPhone.keys) areas.drawnAt(cell)!.key.sourceId,
    };
    final replacedByService = {
      for (final area in areas)
        if (area.isUsableCell && area.key.isFromService) area.key.cell,
    };
    // Otherwise the sizes, and what is replaced, depend on an answer that is
    // asked for with the download.
    final wish = ref.watch(groundWishProvider).valueOrNull;
    final onlyService =
        grounds.offered.isEmpty || wish == GroundWish.mapterhorn;
    final coming = {
      for (final item in ref.watch(terrainAreaDownloadsProvider).items)
        if (item.isPending && item.part == null) item.cell: item.progress,
    };
    final finer = {
      for (final area in areas)
        if (area.isUsable) ?area.key.part: !area.isKnownEmpty,
    };
    // Finer ground whose square never came, or came to nothing.
    final lacking = {
      for (final MapEntry(key: part, value: hasGround) in finer.entries)
        if (hasGround &&
            !onPhone.containsKey(part.cell) &&
            !coming.containsKey(part.cell))
          part.cell,
    };
    final rectangle = _rectangle;
    final needs = rectangle == null || rectangle.isTooLarge
        ? null
        : TerrainRectangleNeeds(rectangle, areas);
    final map = _mapView(finer, {
      for (final cell in {...onPhone.keys, ...coming.keys, ..._selected})
        cell: TerrainSquare(
          ground: onPhone[cell] ?? SquareGround.none,
          selected: _selected.contains(cell),
          progress: coming[cell],
        ),
    });
    final size = MediaQuery.sizeOf(context);
    final panel = SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_layers.tilesNoticeVisible) _tilesNotice(),
          TerrainDownloadsCard(maxListHeight: size.height * 0.2),
          if (_choosingFiner)
            TerrainRectangleBar(
              rectangle: rectangle,
              drawing: _drawing,
              needs: needs,
              serverComesFirst:
                  grounds.offered.isNotEmpty && wish == GroundWish.silexgis,
              onCancel: _endFiner,
              onDrawAgain: _drawFiner,
              onDownload: () => unawaited(_downloadFiner(needs!)),
            )
          else
            TerrainSelectionBar(
              selected: _selected.length,
              again: onlyService
                  ? _selected.where(replacedByService.contains).length
                  : 0,
              tellsSize: onlyService,
              notes: _notesOn(
                onPhone.values.toSet(),
                severalSources: drawnSources.length > 1,
              ),
              onClear: () => setState(_selected.clear),
              onDownload: () => unawaited(_download({..._selected})),
              onDrawFiner: _drawFiner,
              onDownloadLacking: lacking.isEmpty
                  ? null
                  : () => unawaited(
                      // Finer ground lies on this source's squares only.
                      _download(lacking, wish: GroundWish.mapterhorn),
                    ),
            ),
        ],
      ),
    );
    // At least half the screen stays with the map, whatever the panel says.
    if (size.width > size.height) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: map),
          SizedBox(width: math.min(size.width / 2, 360), child: panel),
        ],
      );
    }
    return Column(
      children: [
        Expanded(child: map),
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: size.height / 2),
          child: panel,
        ),
      ],
    );
  }

  static SquareGround _signOf(TerrainArea drawn, OfferedGrounds grounds) =>
      switch (drawn.info!.origin) {
        null => SquareGround.fromService,
        final origin when grounds.isOutOfDate(origin) => SquareGround.outOfDate,
        _ => SquareGround.fromServer,
      };

  static List<String> _notesOn(
    Set<SquareGround> signs, {
    required bool severalSources,
  }) {
    final loc = LocServ.inst;
    return [
      // Two servers, or two versions of one, join as little as any others.
      if (severalSources) loc.t('terrain_picker_two_sources'),
      if (signs.contains(SquareGround.outOfDate))
        loc.t('terrain_picker_out_of_date'),
    ];
  }

  Widget _mapView(
    Map<FineGroundPart, bool> finer,
    Map<GroundTileId, TerrainSquare> squares,
  ) {
    final entrances = [
      for (final item in _places.items)
        if (item.isEntrance) item.point,
    ];
    return FlutterMap(
      mapController: _map,
      options: MapOptions(
        backgroundColor: const Color(0xFFE0E0E0),
        initialCenter: switch (widget.lookAt) {
          final at? => LatLng(at.latitude, at.longitude),
          null => _fallbackCenter,
        },
        initialZoom: TerrainSquaresLayer.gridZoom,
        initialCameraFit: entrances.isEmpty || widget.lookAt != null
            ? null
            : CameraFit.coordinates(
                coordinates: entrances,
                padding: const EdgeInsets.all(48),
                maxZoom: TerrainSquaresLayer.gridZoom + 1.5,
              ),
        minZoom: 2,
        maxZoom: 16,
        onTap: _onTap,
        interactionOptions: InteractionOptions(
          flags: _drawing
              ? InteractiveFlag.none
              : InteractiveFlag.all & ~InteractiveFlag.rotate,
        ),
      ),
      children: [
        ?_layers.buildBaseLayer(),
        ..._layers.buildOverlayLayers(),
        TerrainSquaresLayer(squares: squares, finer: finer),
        CircleLayer(
          circles: [
            for (final point in entrances)
              CircleMarker(
                point: point,
                radius: 4,
                color: const Color(0xFFB71C1C),
                borderColor: Colors.white,
                borderStrokeWidth: 1.5,
              ),
          ],
        ),
        if (_choosingFiner)
          TerrainRectangleLayer(
            rectangle: _rectangle,
            drawing: _drawing,
            onChanged: (rectangle) => setState(() => _rectangle = rectangle),
            onDrawn: () => setState(() => _drawing = false),
          )
        else
          const _ZoomHint(),
        Align(
          alignment: Alignment.bottomLeft,
          child: IgnorePointer(
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Text(
                _layers.attributionText,
                style: TextStyle(
                  fontSize: 10,
                  color: Colors.black.withValues(alpha: 0.65),
                  backgroundColor: Colors.white.withValues(alpha: 0.6),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _tilesNotice() => MaterialBanner(
    leading: const Icon(Icons.cloud_off),
    content: Text(LocServ.inst.t('terrain_picker_tiles_unavailable')),
    actions: [
      TextButton(
        onPressed: _layers.dismissTilesNotice,
        child: Text(LocServ.inst.t('close')),
      ),
    ],
  );
}

/// Shown over the map while it is too far out to tell squares apart.
class _ZoomHint extends StatelessWidget {
  const _ZoomHint();

  @override
  Widget build(BuildContext context) {
    if (MapCamera.of(context).zoom >= TerrainSquaresLayer.gridZoom) {
      return const SizedBox.shrink();
    }
    return Align(
      alignment: Alignment.topCenter,
      child: IgnorePointer(
        child: Card(
          margin: const EdgeInsets.all(12),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text(LocServ.inst.t('terrain_picker_zoom_in')),
          ),
        ),
      ),
    );
  }
}
