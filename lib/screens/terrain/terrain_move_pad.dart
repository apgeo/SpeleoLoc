import 'package:flutter/gestures.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/utils/localization.dart';

/// Moves something over the ground: dragged with the finger, or by a metre
/// at a time with the arrows. North is up on it, whichever way the camera
/// looks.
class TerrainMovePad extends StatelessWidget {
  const TerrainMovePad({super.key, required this.onMoved});

  /// So many metres to the east and to the north.
  final void Function(double east, double north) onMoved;

  /// What a finger moves by. A phone's position of an entrance is seldom off
  /// by more than two strokes over the pad at this.
  static const double metresPerPixel = 0.25;
  static const double step = 1;
  static const double size = 144;

  @override
  Widget build(BuildContext context) {
    final loc = LocServ.inst;
    final scheme = Theme.of(context).colorScheme;
    Widget arrow(
      Alignment at,
      IconData icon,
      String key,
      double east,
      double north,
    ) => Align(
      alignment: at,
      child: IconButton(
        icon: Icon(icon),
        tooltip: loc.t(key),
        onPressed: () => onMoved(east, north),
      ),
    );
    return Semantics(
      label: loc.t('terrain_adjust_pad'),
      child: RawGestureDetector(
        behavior: HitTestBehavior.opaque,
        gestures: {
          PanGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<PanGestureRecognizer>(
                PanGestureRecognizer.new,
                (pan) => pan
                  // Before the panel around it takes the drag for scrolling.
                  ..gestureSettings = const DeviceGestureSettings(touchSlop: 6)
                  ..onUpdate = (drag) => onMoved(
                    drag.delta.dx * metresPerPixel,
                    -drag.delta.dy * metresPerPixel,
                  ),
              ),
        },
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(16),
          ),
          child: SizedBox.square(
            dimension: size,
            child: Stack(
              children: [
                Center(
                  child: Icon(Icons.open_with, size: 32, color: scheme.primary),
                ),
                arrow(
                  Alignment.topCenter,
                  Icons.north,
                  'terrain_adjust_north',
                  0,
                  step,
                ),
                arrow(
                  Alignment.bottomCenter,
                  Icons.south,
                  'terrain_adjust_south',
                  0,
                  -step,
                ),
                arrow(
                  Alignment.centerRight,
                  Icons.east,
                  'terrain_adjust_east',
                  step,
                  0,
                ),
                arrow(
                  Alignment.centerLeft,
                  Icons.west,
                  'terrain_adjust_west',
                  -step,
                  0,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
