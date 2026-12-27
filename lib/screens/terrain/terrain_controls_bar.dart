import 'dart:math' as math;

import 'package:speleoloc/material.dart';
import 'package:speleoloc/screens/terrain/terrain_scene_controller.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_command.dart';
import 'package:speleoloc/utils/localization.dart';

/// The buttons beside the 3D terrain. They stand next to the picture, never
/// on it: its lower edge holds the credits, which must stay readable.
/// They are laid out so that all of them show; where even that is too much, a
/// scroll bar says that there are more.
class TerrainControlsBar extends StatefulWidget {
  const TerrainControlsBar({
    super.key,
    required this.scene,
    required this.vertical,
    required this.onAdjust,
  });

  final TerrainSceneController scene;

  /// In as few columns as show them all, for a screen that is wider than high.
  final bool vertical;

  /// Opens moving and turning the cave by hand.
  final VoidCallback onAdjust;

  @override
  State<TerrainControlsBar> createState() => _TerrainControlsBarState();
}

class _TerrainControlsBarState extends State<TerrainControlsBar> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loc = LocServ.inst;
    final scene = widget.scene;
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
      if (hasCave && scene.movableCave != null)
        _Button(
          icon: Icons.open_with,
          label: loc.t('terrain_view_adjust'),
          onPressed: widget.onAdjust,
        ),
    ];
    final size = _Button.sizeOf(context, least: widget.vertical ? 72 : 0);
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final most = (constraints.maxWidth ~/ size.width).clamp(
            1,
            buttons.length,
          );
          var perRow = most;
          if (widget.vertical) {
            final rows = math.max(1, constraints.maxHeight ~/ size.height);
            perRow = math.min(most, (buttons.length / rows).ceil());
          }
          // In rows as even as they come, so that none is lonely.
          perRow = (buttons.length / (buttons.length / perRow).ceil()).ceil();
          final grid = Column(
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
          return SizedBox(
            width: widget.vertical ? size.width * perRow : null,
            child: Scrollbar(
              controller: _scroll,
              thumbVisibility: true,
              child: SingleChildScrollView(controller: _scroll, child: grid),
            ),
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

  static const double _fontSize = 11;
  static const double _lineHeight = 1.15;
  static const int _lines = 2;

  /// The room one button wants with the label at the caver's text size, two
  /// lines of it, and no narrower than [least].
  static Size sizeOf(BuildContext context, {required double least}) {
    final font = MediaQuery.textScalerOf(context).scale(_fontSize);
    return Size(
      math.max(least, 58 * font / _fontSize),
      math.max(56, 43 + _lines * font * _lineHeight),
    );
  }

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
                  maxLines: _lines,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: _fontSize,
                    height: _lineHeight,
                    color: colour,
                  ),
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
