import 'dart:async';
import 'dart:math' as math;

import 'package:collection/collection.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/cave_geometry_providers.dart';
import 'package:speleoloc/providers/model_viewer_providers.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/providers/terrain_area_providers.dart';
import 'package:speleoloc/providers/terrain_view_providers.dart';
import 'package:speleoloc/screens/settings/terrain_areas_page.dart';
import 'package:speleoloc/screens/terrain/terrain_area_picker_page.dart';
import 'package:speleoloc/screens/terrain/terrain_controls_bar.dart';
import 'package:speleoloc/screens/terrain/terrain_correction_panel.dart';
import 'package:speleoloc/screens/terrain/terrain_layers_controller.dart';
import 'package:speleoloc/screens/terrain/terrain_layers_sheet.dart';
import 'package:speleoloc/screens/terrain/terrain_message.dart';
import 'package:speleoloc/screens/terrain/terrain_notes.dart';
import 'package:speleoloc/screens/terrain/terrain_problem_navigation.dart';
import 'package:speleoloc/screens/terrain/terrain_scene_controller.dart';
import 'package:speleoloc/screens/terrain/terrain_view_texts.dart';
import 'package:speleoloc/services/cave_geometry/cave_placement.dart';
import 'package:speleoloc/services/cave_geometry/survey_foot.dart';
import 'package:speleoloc/services/protected_caves/cave_guard.dart';
import 'package:speleoloc/services/terrain/areas/ground_wish.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_downloads.dart';
import 'package:speleoloc/services/terrain/areas/terrain_grid.dart';
import 'package:speleoloc/services/terrain/areas/terrain_source.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/services/terrain_scene/terrain_cave_loader.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_event.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/utils/route_uncovered.dart';
import 'package:speleoloc/widgets/load_error_view.dart';
import 'package:speleoloc/widgets/model_viewer/model_viewer_unavailable.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';
import 'package:speleoloc/widgets/terrain_areas/terrain_credits_list.dart';
import 'package:speleoloc/widgets/terrain_areas/terrain_download_dialog.dart';
import 'package:speleoloc/widgets/terrain_areas/terrain_downloads_card.dart';
import 'package:speleoloc/widgets/terrain_view/terrain_view_builder.dart';

/// The hillside in 3D with a cave inside it, from the ground and the survey
/// file on this phone.
///
/// Shows [caveUuid] with [model], or with the cave's own choice of model.
/// Without a cave, or for one that cannot be placed, it shows the ground at
/// [spot].
class TerrainViewPage extends ConsumerStatefulWidget {
  const TerrainViewPage({
    super.key,
    this.title,
    this.caveUuid,
    this.model,
    this.spot,
  });

  final String? title;
  final Uuid? caveUuid;
  final DocumentationFile? model;
  final WorldPoint? spot;

  @override
  ConsumerState<TerrainViewPage> createState() => _TerrainViewPageState();
}

class _TerrainViewPageState extends ConsumerState<TerrainViewPage> {
  static final _log = AppLogger.of('TerrainViewPage');

  late final TerrainLayersController _layers;
  late final TerrainSceneController _scene;

  /// The view in which the cave is being moved by hand. One that ends takes
  /// the moving with it, however it ended.
  int? _adjustedView;
  bool get _adjusting =>
      _adjustedView == _scene.viewNumber &&
      _scene.phase == TerrainScenePhase.open;

  bool _saving = false;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    final maps = ref.read(mbTilesRegistryProvider);
    final guards = ref.read(caveGuardCheckProvider);
    _layers = TerrainLayersController(
      config: ref.read(configurationRepositoryProvider),
      scanMaps: maps.scan,
      mapChanges: maps.changes,
      network: ref.read(networkKindProbeProvider),
      client: ref.read(terrainMapClientProvider),
      readGuard: () async => switch (widget.caveUuid) {
        final cave? => await guards.ofCave(cave),
        null => CaveGuard.none,
      },
    );
    _scene = TerrainSceneController(
      others: ref.read(otherEntrancesProvider),
      layers: _layers,
      areas: ref.read(terrainAreaStoreProvider),
      caves: ref.read(terrainCaveLoaderProvider),
      placements: ref.read(entrancePlacementRepositoryProvider),
      pageTimeout: ref.read(modelViewerLoadTimeoutProvider),
      caveUuid: widget.caveUuid,
      model: widget.model,
      spot: widget.spot,
    );
    if (ref.read(terrainViewBuilderProvider) != null) unawaited(_scene.load());
  }

  @override
  void dispose() {
    _scene.dispose();
    _layers.dispose();
    super.dispose();
  }

  void _onEvent(TerrainSceneEvent event) {
    if (event is TerrainSceneFailed) _adjustedView = null;
    _scene.onEvent(event);
    if (event case TerrainEntranceTapped(:final id)) {
      final title = _scene.entranceTitle(id);
      if (title != null) SnackBarService.showInfo(title);
    }
  }

  // ------------------------------------------------------------ other screens

  /// Opens another screen with the view taken down: it may be a 3D view too,
  /// and may change what is drawn here. The view comes back once that screen
  /// has gone for good, so that the two are never up together.
  Future<void> _leaveFor(Future<void> Function() open) async {
    final route = ModalRoute.of(context);
    setState(() => _adjustedView = null);
    _scene.park();
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    await open();
    if (route != null) await untilUncovered(route);
    if (mounted) await _scene.load();
  }

  void _fix(TerrainCaveProblem problem) {
    final subject = _scene.subject!;
    unawaited(
      _leaveFor(
        () => openTerrainProblemFix(
          context,
          caveUuid: widget.caveUuid!,
          subject: subject,
          problem: problem,
        ),
      ),
    );
  }

  /// Whose ground is drawn, when a square beside it, or this one, has some of
  /// another source on this phone too.
  String? _groundSource() {
    final spot = _scene.spot, sourceId = _scene.groundSourceId;
    final square = spot == null
        ? null
        : TerrainGrid.cellAt(spot.latitude, spot.longitude);
    if (sourceId != null && sourceId != TerrainSource.id) {
      // Its installation may have corrected the heights the cave is drawn
      // against; the store takes the answer over, and the ground follows.
      ref.watch(offeredGroundsProvider);
    }
    final areas = ref.watch(terrainAreasProvider).valueOrNull;
    if (square == null || sourceId == null || areas == null) return null;
    final others = areas.any(
      (area) =>
          area.isUsableCell &&
          area.key.sourceId != sourceId &&
          TerrainGrid.isNear(square, area.key.cell),
    );
    if (!others) return null;
    final drawn = areas.firstWhereOrNull(
      (area) => area.key.sourceId == sourceId && area.info != null,
    );
    return drawn?.info!.origin?.serverName ?? TerrainSource.name;
  }

  /// [squares] are to be drawn together with what is here already, and two
  /// sources never are. An installation may have other ground by now, so its
  /// square is asked for again with the others.
  Future<void> _download(Set<GroundTileId> squares) async {
    if (_asking) return;
    _asking = true;
    try {
      final spot = _scene.spot;
      final home = spot == null
          ? null
          : TerrainGrid.cellAt(spot.latitude, spot.longitude);
      final joins = _scene.lacksOnlyHeight;
      final onService = _scene.groundSourceId == TerrainSource.id;
      await offerTerrainDownload(context, ref, {
        ...squares,
        if (joins && !onService) ?home,
      }, wish: joins && onService ? GroundWish.mapterhorn : null);
    } finally {
      _asking = false;
    }
  }

  /// The squares map, for ground beyond the cave's own square. The view stays
  /// up behind it and takes up what arrives.
  void _openSquares() => unawaited(
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TerrainAreaPickerPage(lookAt: _scene.spot),
      ),
    ),
  );

  // --------------------------------------------------------------- placement

  void _beginAdjusting() {
    setState(() => _adjustedView = _scene.viewNumber);
    // The pad has north at its top.
    _scene.turnNorthUp();
  }

  void _stopAdjusting() {
    if (_saving) return;
    setState(() => _adjustedView = null);
    _scene.changeCave((cave) => cave.backToSaved());
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final kept = await _scene.savePlacement();
      if (kept) {
        SnackBarService.showSuccess(LocServ.inst.t('terrain_adjust_saved'));
      } else {
        SnackBarService.showWarning(
          LocServ.inst.t('terrain_adjust_not_mapped'),
        );
      }
      if (mounted) setState(() => _adjustedView = null);
    } catch (e, st) {
      _log.warning('the placement of a cave was not saved', e, st);
      SnackBarService.showError(LocServ.inst.t('terrain_adjust_failed'));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _explainPlacement() async {
    final entrance = _scene.movableCave?.entrance;
    if (entrance == null) return;
    final loc = LocServ.inst;
    final adjust = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(loc.t('terrain_view_approximate')),
        content: Text(
          loc.t('terrain_view_approximate_text', {'entrance': entrance.title}),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(loc.t('close')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(loc.t('terrain_view_adjust')),
          ),
        ],
      ),
    );
    if (adjust == true && mounted && _scene.movableCave != null) {
      _beginAdjusting();
    }
  }

  Future<void> _explainHeight(SurveyFoot foot) async {
    // An entrance at its station is as good as it gets.
    final better = switch (foot.reason) {
      SurveyFootReason.mappedEntrance => null,
      _ when _scene.subject!.entrances.isEmpty => TerrainCaveProblem.noEntrance,
      _ => TerrainCaveProblem.notMapped,
    };
    final improve = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(LocServ.inst.t('terrain_view_height_estimated')),
        content: Text(TerrainViewTexts.estimatedHeight(foot)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(LocServ.inst.t('close')),
          ),
          if (better != null)
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(TerrainViewTexts.fix(better)!),
            ),
        ],
      ),
    );
    if (improve == true && mounted) _fix(better!);
  }

  void _showCredits() => unawaited(
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(LocServ.inst.t('terrain_areas_credits')),
        content: TerrainCreditsList(credits: _scene.credits),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(LocServ.inst.t('close')),
          ),
        ],
      ),
    ),
  );

  // ------------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final builder = ref.watch(terrainViewBuilderProvider);
    return ListenableBuilder(
      listenable: _scene,
      builder: (context, _) => PopScope(
        // Back first gives up moving the cave.
        canPop: !_adjusting,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) _stopAdjusting();
        },
        child: Scaffold(
          appBar: AppBar(
            title: Text(
              widget.title ?? LocServ.inst.t('terrain_view_title'),
              overflow: TextOverflow.ellipsis,
            ),
            actions: [
              if (_scene.phase == TerrainScenePhase.open) ...[
                IconButton(
                  icon: const Icon(Icons.layers),
                  tooltip: LocServ.inst.t('terrain_layers'),
                  onPressed: () => unawaited(
                    showTerrainLayers(context, _layers, spot: _scene.spot),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.grid_on),
                  tooltip: LocServ.inst.t('terrain_picker_title'),
                  onPressed: _openSquares,
                ),
                IconButton(
                  icon: const Icon(Icons.copyright),
                  tooltip: LocServ.inst.t('terrain_areas_credits'),
                  onPressed: _showCredits,
                ),
              ],
            ],
          ),
          body: builder == null
              ? const ModelViewerUnavailable()
              : _body(context, builder),
        ),
      ),
    );
  }

  Widget _body(BuildContext context, TerrainViewBuilder builder) {
    final loc = LocServ.inst;
    switch (_scene.phase) {
      case TerrainScenePhase.loading:
        return const _Opening();
      case TerrainScenePhase.unreadable:
        return LoadErrorView(
          message: loc.t('terrain_view_unreadable'),
          onRetry: () => unawaited(_scene.load()),
        );
      case TerrainScenePhase.noPlace:
        // Whatever else is wrong with the cave, this comes first.
        final problem = _scene.subject!.entrances.isEmpty
            ? TerrainCaveProblem.noEntrance
            : TerrainCaveProblem.noCoordinates;
        return TerrainMessage(
          icon: Icons.wrong_location_outlined,
          title: loc.t('terrain_view_no_place_title'),
          text: TerrainViewTexts.problem(problem),
          actions: [
            FilledButton(
              onPressed: () => _fix(problem),
              child: Text(TerrainViewTexts.fix(problem)!),
            ),
          ],
        );
      case TerrainScenePhase.noGround:
        final squares = _scene.missingSquares;
        final downloads = ref.watch(terrainAreaDownloadsProvider);
        final toAsk = {
          for (final square in squares)
            if (!(downloads.of(square)?.isPending ?? false)) square,
        };
        return TerrainMessage(
          icon: Icons.landscape_outlined,
          title: loc.t('terrain_view_no_ground_title'),
          text: loc.t(
            squares.isEmpty
                ? 'terrain_view_no_ground_exists'
                : _scene.lacksOnlyHeight
                ? 'terrain_view_no_ground_height'
                : 'terrain_view_no_ground',
            {'point': _scene.subject?.foot?.name ?? '?'},
          ),
          actions: [
            if (squares.isNotEmpty)
              OutlinedButton.icon(
                onPressed: _openSquares,
                icon: const Icon(Icons.grid_on),
                label: Text(loc.t('terrain_areas_choose')),
              ),
            if (toAsk.isNotEmpty)
              FilledButton.icon(
                onPressed: () => unawaited(_download(toAsk)),
                icon: const Icon(Icons.download),
                label: Text(loc.t('terrain_view_download')),
              ),
          ],
          below: const TerrainDownloadsCard(),
        );
      case TerrainScenePhase.failed:
        return _failed(_scene.failure!);
      case TerrainScenePhase.open:
        return _open(context, builder);
    }
  }

  Widget _failed(TerrainSceneFailure failure) => TerrainMessage(
    icon: Icons.error_outline,
    isError: true,
    title: LocServ.inst.t('terrain_view_failed_title'),
    text: TerrainViewTexts.failure(failure),
    actions: [
      if (failure == TerrainSceneFailure.ground)
        OutlinedButton(
          onPressed: () => unawaited(
            _leaveFor(
              () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const TerrainAreasPage(),
                ),
              ),
            ),
          ),
          child: Text(LocServ.inst.t('settings_terrain_areas')),
        ),
      // The same WebView would refuse again.
      if (failure != TerrainSceneFailure.tooOld)
        FilledButton(
          onPressed: () => unawaited(_scene.load()),
          child: Text(LocServ.inst.t('retry')),
        ),
    ],
  );

  Widget _open(BuildContext context, TerrainViewBuilder builder) {
    final downloads = ref.watch(terrainAreaDownloadsProvider);
    final cave = _scene.movableCave;
    final size = MediaQuery.sizeOf(context);
    final wide = size.width > size.height;
    final view = ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          KeyedSubtree(
            key: ValueKey(_scene.viewNumber),
            child: builder(controller: _scene.view, onEvent: _onEvent),
          ),
          Align(
            alignment: Alignment.topLeft,
            // The lower half stays free, whatever there is to say.
            child: FractionallySizedBox(
              heightFactor: 0.5,
              alignment: Alignment.topLeft,
              child: Align(
                alignment: Alignment.topLeft,
                child: TerrainNotes(
                  scene: _scene,
                  groundSource: _groundSource(),
                  onFixProblem: _fix,
                  onExplainPlacement: () => unawaited(_explainPlacement()),
                  onExplainHeight: (foot) => unawaited(_explainHeight(foot)),
                  onAdjust: _beginAdjusting,
                ),
              ),
            ),
          ),
          if (_scene.isBusy)
            const Align(
              alignment: Alignment.topCenter,
              child: LinearProgressIndicator(),
            ),
        ],
      ),
    );
    final below = [
      // Those that arrived need no word here: their ground is drawn.
      if (!_adjusting &&
          downloads.items.any(
            (i) => i.state != TerrainDownloadState.done || i.foundNothing,
          ))
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: size.height * 0.35),
          child: const SingleChildScrollView(
            child: TerrainDownloadsCard(maxListHeight: 80),
          ),
        ),
    ];
    final controls = _adjusting && cave != null
        ? TerrainCorrectionPanel(
            cave: cave,
            onChange: _scene.changeCave,
            onSave: _saving ? null : () => unawaited(_save()),
            onCancel: _stopAdjusting,
          )
        : TerrainControlsBar(
            scene: _scene,
            vertical: wide,
            onAdjust: _beginAdjusting,
          );
    // One Flex for both shapes, so that turning the phone moves the view
    // instead of building another.
    return SafeArea(
      top: false,
      child: Flex(
        direction: wide ? Axis.horizontal : Axis.vertical,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: view),
          if (wide)
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: math.min(size.width * 0.45, 340),
              ),
              child: below.isEmpty
                  ? controls
                  : SizedBox(
                      width: 260,
                      child: Column(
                        children: [
                          ...below,
                          Expanded(child: controls),
                        ],
                      ),
                    ),
            )
          else ...[
            ...below,
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: size.height * 0.5),
              child: controls,
            ),
          ],
        ],
      ),
    );
  }
}

class _Opening extends StatelessWidget {
  const _Opening();

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black,
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text(
            LocServ.inst.t('terrain_view_loading'),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white),
          ),
        ],
      ),
    ),
  );
}
