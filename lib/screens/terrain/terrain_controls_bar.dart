import 'dart:math' as math;

import 'package:speleoloc/material.dart';
import 'package:speleoloc/screens/terrain/terrain_scene_controller.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_command.dart';
import 'package:speleoloc/utils/localization.dart';

/// The buttons beside the 3D terrain. They stand next to the picture, never
/// on it: its lower edge holds the credits, which must stay readable.
class TerrainControlsBar extends StatelessWidget {
  const TerrainControlsBar({
    super.key,
    required this.scene,
    required this.vertical,
    required this.onAdjust,
  });

  final TerrainSceneController scene;

  /// One column, for a screen that is wider than high.
  final bool vertical;

  /// Opens moving and turning the cave by hand.
  final VoidCallback onAdjust;

  /// Of one button, at the usual text size.
  static const double _width = 58;

  @override
  Widget build(BuildContext context) {
    final loc = LocServ.inst;
    final hasCave = scene.cave != null && !scene.caveFailed;
    final cutAway = scene.surfaceMode == TerrainSurfaceMode.cutaway;
    final hasWalls = scene.cave?.geometry.wallsGlb != null;
    final buttons = [
      if (hasCave) ...[
        _Button(
          icon: Icons.content_cut,
          label: loc.t('terrain_view_cut'),
          hint: loc.t('terrain_view_cut_hint'),
          selected: cutAway,
          onPressed: () => scene.setSurfaceMode(
            cutAway ? TerrainSurfaceMode.overlay : TerrainSurfaceMode.cutaway,
          ),
        ),
        if (hasWalls)
          _Button(
            icon: Icons.view_in_ar,
            label: loc.t('terrain_view_walls'),
            selected: scene.showWalls,
            onPressed: () => scene.setParts(walls: !scene.showWalls),
          ),
        _Button(
          icon: Icons.polyline_outlined,
          label: loc.t('terrain_view_line'),
          selected: scene.showLine,
          onPressed: () => scene.setParts(line: !scene.showLine),
        ),
      ],
      _Button(
        icon: Icons.navigation_outlined,
        label: loc.t('terrain_view_north'),
        onPressed: scene.turnNorthUp,
      ),
      _Button(
        icon: Icons.center_focus_strong,
        label: loc.t(
          hasCave ? 'terrain_view_whole_cave' : 'terrain_view_back_to_place',
        ),
        onPressed: scene.flyHome,
      ),
      if (hasCave)
        _Button(
          icon: Icons.open_with,
          label: loc.t('terrain_view_adjust'),
          onPressed: onAdjust,
        ),
    ];
    final width = MediaQuery.textScalerOf(context).scale(_width);
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: vertical
          ? SizedBox(
              width: math.max(72, width),
              child: SingleChildScrollView(child: Column(children: buttons)),
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                // In rows as even as they come, so that none is lonely.
                final most = math.max(1, constraints.maxWidth ~/ width);
                final rows = (buttons.length / most).ceil();
                final perRow = (buttons.length / rows).ceil();
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < buttons.length; i += perRow)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final button in buttons.skip(i).take(perRow))
                            Expanded(child: button),
                        ],
                      ),
                  ],
                );
              },
            ),
    );
  }
}

class _Button extends StatelessWidget {
  const _Button({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.hint,
    this.selected,
  });

  final IconData icon;
  final String label;
  final String? hint;

  /// Null for a button that does something once.
  final bool? selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final on = selected ?? false;
    final colour = on ? scheme.onSecondaryContainer : scheme.onSurfaceVariant;
    final button = Semantics(
      button: true,
      toggled: selected,
      child: InkWell(
        onTap: onPressed,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DecoratedBox(
                  decoration: ShapeDecoration(
                    shape: const StadiumBorder(),
                    color: on ? scheme.secondaryContainer : null,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 3,
                    ),
                    child: Icon(icon, size: 22, color: colour),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, height: 1.15, color: colour),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return hint == null ? button : Tooltip(message: hint, child: button);
  }
}
