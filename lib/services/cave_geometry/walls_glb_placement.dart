import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:speleoloc/services/cave_geometry/glb_layout.dart';

/// The wall model [glb] turned about the vertical through its zero point and
/// stretched horizontally, by its node's own transform alone: the vertices
/// are copied as they are, and [glb] stays untouched.
///
/// [turnDegrees] counts as a compass does, clockwise seen from above: at 90,
/// what pointed north points east. [horizontalScale] leaves heights alone.
/// Both replace what an earlier call set. The 3D engine has no turn of its
/// own for a model, so this is the only place for one.
Uint8List placeWallsGlb(
  Uint8List glb, {
  required double turnDegrees,
  required double horizontalScale,
}) {
  if (!turnDegrees.isFinite) {
    throw ArgumentError.value(turnDegrees, 'turnDegrees');
  }
  if (!horizontalScale.isFinite || horizontalScale <= 0) {
    throw ArgumentError.value(horizontalScale, 'horizontalScale');
  }
  final (:json, :binary) = splitGlb(glb);
  final root = jsonDecode(utf8.decode(json)) as Map<String, dynamic>;
  final node = (root['nodes'] as List).cast<Map<String, dynamic>>().firstWhere(
    (node) => node['name'] == wallsNodeName,
  );
  // glTF turns anticlockwise about +Y, which points up.
  final half = -(turnDegrees % 360) * math.pi / 360;
  node['rotation'] = [0.0, math.sin(half), 0.0, math.cos(half)];
  node['scale'] = [horizontalScale, 1.0, horizontalScale];
  return assembleGlb(utf8.encode(jsonEncode(root)), [binary]);
}
