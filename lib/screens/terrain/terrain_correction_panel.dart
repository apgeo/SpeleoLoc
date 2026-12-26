import 'package:speleoloc/material.dart';
import 'package:speleoloc/screens/terrain/terrain_move_pad.dart';
import 'package:speleoloc/screens/terrain/terrain_placed_cave.dart';
import 'package:speleoloc/services/cave_geometry/entrance_placement.dart';
import 'package:speleoloc/services/cave_geometry/placement_correction.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/utils/uuid.dart';

/// Moving, raising and turning the cave by hand, and choosing the entrance
/// it hangs on. The view follows each step; only [onSave] keeps it.
class TerrainCorrectionPanel extends StatelessWidget {
  const TerrainCorrectionPanel({
    super.key,
    required this.cave,
    required this.onChange,
    required this.onSave,
    required this.onCancel,
  });

  final TerrainPlacedCave cave;
  final void Function(void Function(TerrainPlacedCave cave) change) onChange;

  /// Null while it is being saved.
  final VoidCallback? onSave;
  final VoidCallback onCancel;

  static const double _heightStep = 0.5;
  static const double _turnStep = 1;

  void _correct({
    double east = 0,
    double north = 0,
    double up = 0,
    double? turnDegrees,
    bool settled = true,
  }) => onChange((cave) {
    final now = cave.correction;
    cave.correct(
      PlacementCorrection(
        turnDegrees: _wrapped(turnDegrees ?? now.turnDegrees),
        shiftEast: now.shiftEast + east,
        shiftNorth: now.shiftNorth + north,
        shiftUp: now.shiftUp + up,
      ),
    );
    if (settled) cave.settle();
  });

  static double _wrapped(double degrees) => degrees > 180
      ? degrees - 360
      : degrees < -180
      ? degrees + 360
      : degrees;

  @override
  Widget build(BuildContext context) {
    final loc = LocServ.inst;
    final by = cave.correction;
    String metres(double value) =>
        // Never "-0.0".
        (value.abs() < 0.05 ? 0.0 : value).toStringAsFixed(1);
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  if (cave.entrances.length > 1) _entrancePicker(),
                  Wrap(
                    alignment: WrapAlignment.spaceEvenly,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      TerrainMovePad(
                        onMoved: (east, north) =>
                            _correct(east: east, north: north, settled: false),
                      ),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _Stepper(
                            label: loc.t('terrain_adjust_height'),
                            value: '${metres(by.shiftUp)} m',
                            lessIcon: Icons.arrow_downward,
                            moreIcon: Icons.arrow_upward,
                            less: loc.t('terrain_adjust_down'),
                            more: loc.t('terrain_adjust_up'),
                            onLess: () => _correct(up: -_heightStep),
                            onMore: () => _correct(up: _heightStep),
                          ),
                          _Stepper(
                            label: loc.t('terrain_adjust_turn'),
                            value: '${metres(by.turnDegrees)}°',
                            lessIcon: Icons.rotate_left,
                            moreIcon: Icons.rotate_right,
                            less: loc.t('terrain_adjust_turn_left'),
                            more: loc.t('terrain_adjust_turn_right'),
                            onLess: () => _correct(
                              turnDegrees: by.turnDegrees - _turnStep,
                            ),
                            onMore: () => _correct(
                              turnDegrees: by.turnDegrees + _turnStep,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  Slider(
                    min: -180,
                    max: 180,
                    value: by.turnDegrees,
                    label: loc.t('terrain_adjust_turn'),
                    semanticFormatterCallback: (value) => '${metres(value)}°',
                    onChanged: (value) => _correct(
                      turnDegrees: value.roundToDouble(),
                      settled: false,
                    ),
                    onChangeEnd: (_) => onChange((cave) => cave.settle()),
                  ),
                  Text(
                    loc.t('terrain_adjust_shift', {
                      'east': metres(by.shiftEast),
                      'north': metres(by.shiftNorth),
                    }),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              children: [
                TextButton(
                  onPressed: by == PlacementCorrection.none
                      ? null
                      : () => onChange(
                          (cave) => cave
                            ..correct(PlacementCorrection.none)
                            ..settle(),
                        ),
                  child: Text(loc.t('terrain_adjust_reset')),
                ),
                TextButton(onPressed: onCancel, child: Text(loc.t('cancel'))),
                FilledButton(onPressed: onSave, child: Text(loc.t('save'))),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _entrancePicker() => DropdownButtonFormField<Uuid>(
    initialValue: cave.entrance.placeUuid,
    isExpanded: true,
    decoration: InputDecoration(
      labelText: LocServ.inst.t('terrain_adjust_entrance'),
    ),
    items: [
      for (final PlacementEntrance entrance in cave.entrances)
        DropdownMenuItem(
          value: entrance.placeUuid,
          child: Text(entrance.title, overflow: TextOverflow.ellipsis),
        ),
    ],
    onChanged: (chosen) => onChange(
      (cave) => cave.standBy(
        cave.entrances.firstWhere((entrance) => entrance.placeUuid == chosen),
      ),
    ),
  );
}

/// A value with a button on either side that changes it by a step.
class _Stepper extends StatelessWidget {
  const _Stepper({
    required this.label,
    required this.value,
    required this.lessIcon,
    required this.moreIcon,
    required this.less,
    required this.more,
    required this.onLess,
    required this.onMore,
  });

  final String label;
  final String value;
  final IconData lessIcon;
  final IconData moreIcon;
  final String less;
  final String more;
  final VoidCallback onLess;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton(icon: Icon(lessIcon), tooltip: less, onPressed: onLess),
      SizedBox(
        width: MediaQuery.textScalerOf(context).scale(64),
        child: Column(
          children: [
            Text(label, style: Theme.of(context).textTheme.bodySmall),
            Text(value),
          ],
        ),
      ),
      IconButton(icon: Icon(moreIcon), tooltip: more, onPressed: onMore),
    ],
  );
}
