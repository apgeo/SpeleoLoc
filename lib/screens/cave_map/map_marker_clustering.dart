import 'dart:ui';

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

/// One input point for the clustering pass: the caller's item plus its
/// screen-space position.
class ClusterPoint<T> {
  const ClusterPoint(this.item, this.offset);

  final T item;
  final Offset offset;
}

/// Screen-space grid clustering: points sharing a grid cell of [cellSize]
/// logical pixels merge into one group. O(n) and allocation-light — the
/// cell quantization (rather than a true radius) is the same trade
/// Leaflet-style cluster plugins make for their grid pass. Group order
/// follows the first member's position in [points].
List<List<ClusterPoint<T>>> clusterByGrid<T>(
  List<ClusterPoint<T>> points, {
  double cellSize = 64,
}) {
  final cells = <(int, int), List<ClusterPoint<T>>>{};
  for (final point in points) {
    final key = (
      (point.offset.dx / cellSize).floor(),
      (point.offset.dy / cellSize).floor(),
    );
    (cells[key] ??= []).add(point);
  }
  return [...cells.values];
}

/// Where [point] sits on the grid [clusterByGrid] groups by: in world pixels
/// at the whole zoom level below [camera]'s. Screen pixels would move the
/// cell edges with every pan, so places would join and leave clusters as
/// the map moved under the finger; a fractional zoom would do the same
/// while pinching.
Offset clusterGridOffset(MapCamera camera, LatLng point) =>
    camera.projectAtZoom(point, camera.zoom.floorToDouble());
