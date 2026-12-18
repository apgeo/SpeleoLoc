import 'package:speleoloc/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

/// The red pin marking the point being placed. Draggable: panning the
/// pin moves the point under the finger (without panning the map), as a
/// finer-grained alternative to tapping the target location.
class CaveMapPendingPin extends StatefulWidget {
  const CaveMapPendingPin({
    super.key,
    required this.point,
    required this.onDragged,
  });

  final LatLng point;
  final ValueChanged<LatLng> onDragged;

  @override
  State<CaveMapPendingPin> createState() => _CaveMapPendingPinState();
}

class _CaveMapPendingPinState extends State<CaveMapPendingPin> {
  /// Where the point was on screen when the drag began, and how far the
  /// finger has moved since. Each update is placed from these rather than
  /// from [CaveMapPendingPin.point]: moves that arrive before the parent
  /// rebuilds with the reported point would otherwise each be applied to
  /// the same stale point, and the pin would lag the finger.
  Offset? _dragOrigin;
  Offset _dragged = Offset.zero;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (_) {
        _dragOrigin = MapCamera.of(context).latLngToScreenOffset(widget.point);
        _dragged = Offset.zero;
      },
      onPanUpdate: (details) {
        final camera = MapCamera.of(context);
        final origin = _dragOrigin ??= camera.latLngToScreenOffset(
          widget.point,
        );
        _dragged += details.delta;
        widget.onDragged(camera.screenOffsetToLatLng(origin + _dragged));
      },
      onPanEnd: (_) => _dragOrigin = null,
      onPanCancel: () => _dragOrigin = null,
      child: const Icon(
        Icons.location_on,
        size: 40,
        color: Color(0xFFD32F2F),
        shadows: [Shadow(color: Colors.white, blurRadius: 4)],
      ),
    );
  }
}
