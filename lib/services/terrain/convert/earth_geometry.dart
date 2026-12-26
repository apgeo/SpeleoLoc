/// The shape of the earth (WGS84) and what a ground tile's header says about
/// a set of points on it. Positions are earth-centred metres: x towards 0° E
/// on the equator, y towards 90° E, z towards the north pole.
///
/// Sphere and horizon point follow CesiumJS step by step, because it decides
/// from them which tiles it draws at all.
library;

import 'dart:math' as math;
import 'dart:typed_data';

const double equatorialRadius = 6378137.0;
const double polarRadius = 6356752.3142451793;

typedef EarthVector = ({double x, double y, double z});
typedef BoundingSphere = ({EarthVector center, double radius});

double _length(double x, double y, double z) =>
    math.sqrt(x * x + y * y + z * z);

/// Radii of the ellipsoid at a latitude: [normal] is the distance along the
/// vertical to the axis, [meridian] the radius of the north-south curve.
({double normal, double meridian}) curvatureRadii(double latitude) {
  const a2 = equatorialRadius * equatorialRadius;
  const b2 = polarRadius * polarRadius;
  final c = math.cos(latitude), s = math.sin(latitude);
  final gamma = math.sqrt(a2 * c * c + b2 * s * s);
  return (normal: a2 / gamma, meridian: a2 * b2 / (gamma * gamma * gamma));
}

/// A sphere around the first [count] positions (x, y, z each): the smaller
/// one of Ritter's and the one around the middle of the box.
BoundingSphere boundingSphereOf(Float64List positions, int count) {
  // For each axis, the offsets of its lowest and highest position.
  final low = [0, 0, 0], high = [0, 0, 0];
  final end = count * 3;
  for (var p = 3; p < end; p += 3) {
    for (var axis = 0; axis < 3; axis++) {
      final v = positions[p + axis];
      if (v < positions[low[axis] + axis]) low[axis] = p;
      if (v > positions[high[axis] + axis]) high[axis] = p;
    }
  }
  var from = 0, to = 0;
  var widest = -1.0;
  for (var axis = 0; axis < 3; axis++) {
    final a = low[axis], b = high[axis];
    final dx = positions[b] - positions[a];
    final dy = positions[b + 1] - positions[a + 1];
    final dz = positions[b + 2] - positions[a + 2];
    final span = dx * dx + dy * dy + dz * dz;
    if (span > widest) {
      widest = span;
      from = a;
      to = b;
    }
  }
  var cx = (positions[from] + positions[to]) * 0.5;
  var cy = (positions[from + 1] + positions[to + 1]) * 0.5;
  var cz = (positions[from + 2] + positions[to + 2]) * 0.5;
  var radius = _length(
    positions[to] - cx,
    positions[to + 1] - cy,
    positions[to + 2] - cz,
  );

  final boxX = (positions[low[0]] + positions[high[0]]) * 0.5;
  final boxY = (positions[low[1] + 1] + positions[high[1] + 1]) * 0.5;
  final boxZ = (positions[low[2] + 2] + positions[high[2] + 2]) * 0.5;
  var boxRadius = 0.0;
  for (var p = 0; p < end; p += 3) {
    final x = positions[p], y = positions[p + 1], z = positions[p + 2];
    boxRadius = math.max(boxRadius, _length(x - boxX, y - boxY, z - boxZ));
    final distance = _length(x - cx, y - cy, z - cz);
    if (distance > radius) {
      radius = (radius + distance) * 0.5;
      final shift = distance - radius;
      cx = (radius * cx + shift * x) / distance;
      cy = (radius * cy + shift * y) / distance;
      cz = (radius * cz + shift * z) / distance;
    }
  }
  return radius < boxRadius
      ? (center: (x: cx, y: cy, z: cz), radius: radius)
      : (center: (x: boxX, y: boxY, z: boxZ), radius: boxRadius);
}

/// The horizon point of the first [count] positions, in the direction of
/// [middle]: when the earth hides it, it hides all of them. In units of the
/// ellipsoid's radii.
///
/// Null for points spread so far round the earth that they have none.
EarthVector? horizonPointOf(
  EarthVector middle,
  Float64List positions,
  int count,
) {
  var dx = middle.x / equatorialRadius;
  var dy = middle.y / equatorialRadius;
  var dz = middle.z / polarRadius;
  final length = _length(dx, dy, dz);
  dx /= length;
  dy /= length;
  dz /= length;

  var farthest = 0.0;
  for (var p = 0; p < count * 3; p += 3) {
    var x = positions[p] / equatorialRadius;
    var y = positions[p + 1] / equatorialRadius;
    var z = positions[p + 2] / polarRadius;
    final m = _length(x, y, z);
    x /= m;
    y /= m;
    z /= m;
    // A point below the ellipsoid counts as lying on it.
    final magnitude = math.max(1.0, m);
    final cosAlpha = x * dx + y * dy + z * dz;
    final sinAlpha = _length(y * dz - z * dy, z * dx - x * dz, x * dy - y * dx);
    final cosBeta = 1 / magnitude;
    final sinBeta = math.sqrt(magnitude * magnitude - 1) * cosBeta;
    final needed = 1 / (cosAlpha * cosBeta - sinAlpha * sinBeta);
    if (!(needed > 0 && needed.isFinite)) return null;
    farthest = math.max(farthest, needed);
  }
  return (x: dx * farthest, y: dy * farthest, z: dz * farthest);
}

/// Packs a unit vector into two bytes (octahedral coding): the first byte in
/// the low eight bits, the second above it.
int encodeNormal(double x, double y, double z) {
  final sum = x.abs() + y.abs() + z.abs();
  var u = x / sum, v = y / sum;
  if (z < 0) {
    final folded = (1 - v.abs()) * (u < 0 ? -1 : 1);
    v = (1 - u.abs()) * (v < 0 ? -1 : 1);
    u = folded;
  }
  return _toByte(u) | (_toByte(v) << 8);
}

int _toByte(double v) => ((v.clamp(-1.0, 1.0) * 0.5 + 0.5) * 255).round();
