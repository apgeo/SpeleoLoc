import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:speleoloc/screens/terrain/terrain_placed_cave.dart';
import 'package:speleoloc/screens/terrain/terrain_layers_controller.dart';
import 'package:speleoloc/screens/terrain/terrain_scene_controller.dart';
import 'package:speleoloc/screens/terrain/terrain_surveyed_cave.dart';
import 'package:speleoloc/screens/terrain/terrain_view_texts.dart';
import 'package:speleoloc/services/cave_geometry/survey_foot.dart';
import 'package:speleoloc/services/protected_caves/cave_guard.dart';
import 'package:speleoloc/services/terrain_scene/terrain_cave_loader.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_command.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_event.dart';
import 'package:speleoloc/utils/localization.dart';

enum _Kind {
  graphicsLost,
  map,
  groundSource,
  caveProblem,
  caveFailed,
  caveWaits,
  needsCheck,
  fit,
  dispute,
  cutaway,
  walls,
}

typedef _Note = ({
  _Kind kind,
  String text,
  String? action,
  VoidCallback? onAction,
});

/// What the caver should know about the picture, over its upper edge: that
/// the cave is placed only roughly, which of its models is drawn, what is
/// missing, what is going on.
///
/// A note can be put away, and comes back when it says something else. One
/// that offers a way to put things right leaves a small button for it.
class TerrainNotes extends StatefulWidget {
  const TerrainNotes({
    super.key,
    required this.scene,
    this.groundSource,
    required this.onFixProblem,
    required this.onExplainPlacement,
    required this.onExplainHeight,
    required this.onAdjust,
  });

  final TerrainSceneController scene;

  /// Where the ground drawn is from, when there is some of another source
  /// around it, which is not drawn.
  final String? groundSource;

  /// Opens the screen that puts the cave's problem right.
  final ValueChanged<TerrainCaveProblem> onFixProblem;
  final VoidCallback onExplainPlacement;

  /// Says why the height of a cave that is otherwise exactly placed is not.
  final ValueChanged<SurveyFoot> onExplainHeight;
  final VoidCallback onAdjust;

  @override
  State<TerrainNotes> createState() => _TerrainNotesState();
}

class _TerrainNotesState extends State<TerrainNotes> {
  final _putAway = <_Kind, String>{};

  List<_Note> _notes() {
    final loc = LocServ.inst;
    final scene = widget.scene;
    final cave = scene.cave;
    _Note plain(_Kind kind, String key) =>
        (kind: kind, text: loc.t(key), action: null, onAction: null);

    final cut = scene.surfaceMode == TerrainSurfaceMode.cutaway && cave != null
        ? scene.surface
        : null;
    final cutText = switch (cut) {
      null => null,
      TerrainSurfaceChanged(cutawayAvailable: false) =>
        'terrain_view_cut_unavailable',
      TerrainSurfaceChanged(pausedBy: CutawayPause.angle) =>
        'terrain_view_cut_angle',
      TerrainSurfaceChanged(pausedBy: CutawayPause.belowSurface) =>
        'terrain_view_cut_below',
      TerrainSurfaceChanged() => null,
    };
    final wallsText = cave == null || !scene.showsCave
        ? null
        : cave.geometry.wallsTooLarge
        ? 'terrain_view_walls_too_many'
        : cave.geometry.wallTriangles == 0
        ? 'terrain_view_no_walls'
        : scene.walls == TerrainWallsState.failed
        ? 'terrain_view_walls_failed'
        : null;
    return [
      if (scene.isRebuilding)
        plain(_Kind.graphicsLost, 'terrain_view_graphics_lost'),
      if (scene.subject?.problem case final problem?)
        (
          kind: _Kind.caveProblem,
          text: TerrainViewTexts.problem(problem),
          action: TerrainViewTexts.fix(problem),
          onAction: () => widget.onFixProblem(problem),
        ),
      if (scene.layers.problem case final problem?)
        (
          kind: _Kind.map,
          text: loc.t(
            switch (problem) {
              TerrainMapProblem.offline => 'terrain_layers_offline',
              TerrainMapProblem.unreadable => 'terrain_layers_unreadable',
              TerrainMapProblem.withheld =>
                scene.layers.guard == CaveGuard.protected
                    ? 'terrain_layers_withheld'
                    : 'terrain_layers_withheld_unknown',
            },
            {'map': scene.layers.chosenName ?? ''},
          ),
          action: loc.t(
            problem == TerrainMapProblem.withheld
                ? 'terrain_layers_show_here'
                : 'retry',
          ),
          onAction: () => unawaited(
            problem == TerrainMapProblem.withheld
                ? scene.layers.showHere()
                : scene.layers.tryAgain(),
          ),
        ),
      if (widget.groundSource case final source?)
        (
          kind: _Kind.groundSource,
          text: loc.t('terrain_view_ground_source', {'source': source}),
          action: null,
          onAction: null,
        ),
      if (scene.caveFailed) plain(_Kind.caveFailed, 'terrain_view_cave_failed'),
      if (scene.caveWaits) plain(_Kind.caveWaits, 'terrain_view_cave_waits'),
      if (scene.showsCave && (scene.movableCave?.entrance.needsCheck ?? false))
        (
          kind: _Kind.needsCheck,
          text: loc.t('terrain_view_needs_check'),
          action: loc.t('terrain_view_adjust'),
          onAction: widget.onAdjust,
        ),
      if (scene.showsCave)
        if (scene.subject?.fit case final fit?)
          (
            kind: _Kind.fit,
            text: TerrainViewTexts.fit(fit),
            action: null,
            onAction: null,
          ),
      if (scene.showsCave)
        if (scene.subject?.dispute case final dispute?)
          (
            kind: _Kind.dispute,
            text: loc.t('terrain_view_servers_apart', {
              'distance': TerrainViewTexts.distance(dispute.distanceM),
              'server': dispute.server,
            }),
            action: null,
            onAction: null,
          ),
      if (cutText != null) plain(_Kind.cutaway, cutText),
      if (wallsText != null) plain(_Kind.walls, wallsText),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final notes = _notes();
    bool isPutAway(_Note note) => _putAway[note.kind] == note.text;
    final cave = widget.scene.cave;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          if (widget.scene.showsCave) ...[
            if (cave is TerrainPlacedCave)
              ActionChip(
                avatar: const Icon(Icons.info_outline, size: 18),
                label: Text(LocServ.inst.t('terrain_view_approximate')),
                onPressed: widget.onExplainPlacement,
              ),
            if (cave case TerrainSurveyedCave(:final groundedAt?))
              ActionChip(
                avatar: const Icon(Icons.info_outline, size: 18),
                label: Text(LocServ.inst.t('terrain_view_height_estimated')),
                onPressed: () => widget.onExplainHeight(groundedAt),
              ),
            if (widget.scene.subject case TerrainCaveSubject(
              isOneOfSeveral: true,
              :final model?,
            ))
              Chip(
                avatar: const Icon(Icons.view_in_ar, size: 18),
                label: Text(
                  LocServ.inst.t('terrain_view_which_model', {
                    'title': model.title,
                  }),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          for (final note in notes)
            if (!isPutAway(note))
              _NoteCard(
                note: note,
                onPutAway: () =>
                    setState(() => _putAway[note.kind] = note.text),
              )
            else if (note.action case final action?)
              ActionChip(
                avatar: const Icon(Icons.error_outline, size: 18),
                label: Text(action),
                tooltip: note.text,
                onPressed: note.onAction,
              ),
        ],
      ),
    );
  }
}

class _NoteCard extends StatelessWidget {
  const _NoteCard({required this.note, required this.onPutAway});

  final _Note note;
  final VoidCallback onPutAway;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 420),
    child: Material(
      color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.94),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.only(left: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(note.text),
                  ),
                  if (note.action case final action?)
                    TextButton(
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        alignment: Alignment.centerLeft,
                      ),
                      onPressed: note.onAction,
                      child: Text(action),
                    ),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.close, size: 20),
              tooltip: LocServ.inst.t('close'),
              onPressed: onPutAway,
            ),
          ],
        ),
      ),
    ),
  );
}
