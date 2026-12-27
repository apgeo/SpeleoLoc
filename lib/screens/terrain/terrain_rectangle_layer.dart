import 'package:flutter/gestures.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/services/terrain/areas/terrain_rectangle.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// The rectangle for finer ground, over a map that is not rotated.
///
/// While [drawing], a finger drawn across the map makes it, so the map must
/// not move under that finger. Afterwards each corner can be dragged.
class TerrainRectangleLayer extends StatefulWidget {
  const TerrainRectangleLayer({
    super.key,
    required this.rectangle,
    required this.drawing,
    required this.onChanged,
    required this.onDrawn,
  });

  final TerrainRectangle? rectangle;
  final bool drawing;
  final ValueChanged<TerrainRectangle> onChanged;

  /// The finger that was drawing has been lifted.
  final VoidCallback onDrawn;

  @override
  State<TerrainRectangleLayer> createState() => _TerrainRectangleLayerState();
}

class _TerrainRectangleLayerState extends State<TerrainRectangleLayer> {
  static const Color _color = Color(0xFFC2410C);
  static const double _handle = 44;

  /// The corner that stays while another one is dragged.
  GroundTileId? _fixed;

  void _dragTo(Offset position, MapCamera camera) {
    final fixed = _fixed;
    if (fixed == null) return;
    final next = TerrainRectangle(fixed, _unitAt(position, camera));
    if (next != widget.rectangle) widget.onChanged(next);
  }

  GroundTileId _unitAt(Offset position, MapCamera camera) {
    final at = camera.screenOffsetToLatLng(position);
    return TerrainRectangle.unitAt(at.latitude, at.longitude);
  }

  Rect _onScreen(TerrainRectangle rectangle, MapCamera camera) {
    final b = rectangle.bounds;
    return Rect.fromPoints(
      camera.latLngToScreenOffset(LatLng(b.north, b.west)),
      camera.latLngToScreenOffset(LatLng(b.south, b.east)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    final rectangle = widget.rectangle;
    final rect = rectangle == null ? null : _onScreen(rectangle, camera);
    return Stack(
      children: [
        if (rect != null)
          Positioned.fromRect(
            rect: rect,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: _color.withValues(alpha: 0.25),
                  border: Border.all(color: _color, width: 3),
                ),
              ),
            ),
          ),
        if (widget.drawing)
          Positioned.fill(
            // Or the rectangle, once there is one, would take its place in
            // the list and the finger would be lost.
            key: const ValueKey('drawing'),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.down,
              onPanStart: (details) {
                _fixed = _unitAt(details.localPosition, camera);
                _dragTo(details.localPosition, camera);
              },
              onPanUpdate: (details) => _dragTo(details.localPosition, camera),
              onPanEnd: (_) => widget.onDrawn(),
              onPanCancel: () => _fixed = null,
            ),
          )
        else if (rectangle != null && rect != null)
          for (final (i, corner) in rectangle.corners.indexed)
            _corner(i, corner.opposite, _place(rect, i), camera),
      ],
    );
  }

  /// A little outside, so that the corners of a small one can be told apart.
  static Offset _place(Rect rect, int corner) {
    final outside = rect.inflate(8);
    return switch (corner) {
      0 => outside.bottomLeft,
      1 => outside.bottomRight,
      2 => outside.topRight,
      _ => outside.topLeft,
    };
  }

  Widget _corner(
    int number,
    GroundTileId opposite,
    Offset at,
    MapCamera camera,
  ) => Positioned(
    // By number: dragged past its opposite, a corner becomes another one, and
    // the finger is still on the widget it began on.
    key: ValueKey(number),
    left: at.dx - _handle / 2,
    top: at.dy - _handle / 2,
    width: _handle,
    height: _handle,
    child: RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: {
        _HandleDrag: GestureRecognizerFactoryWithHandlers<_HandleDrag>(
          _HandleDrag.new,
          (drag) => drag
            ..dragStartBehavior = DragStartBehavior.down
            ..onStart = ((_) => _fixed = opposite)
            ..onUpdate = (details) =>
                _dragTo(_inLayer(details.globalPosition), camera),
        ),
      },
      child: Center(
        child: Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
            border: Border.all(color: _color, width: 4),
          ),
        ),
      ),
    ),
  );

  Offset _inLayer(Offset global) =>
      (context.findRenderObject()! as RenderBox).globalToLocal(global);
}

/// Takes the finger at once: the map below wants it as well, to move.
class _HandleDrag extends PanGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}
