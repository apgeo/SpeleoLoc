import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/terrain/convert/earth_geometry.dart';

/// The expected numbers are what CesiumJS 1.148.1 answers for the same input.
void main() {
  // Five places near 10° E 20° N, from 40 m below to 2500 m above the sea.
  final positions = Float64List.fromList([
    5904838.698311643, 1041182.3792437945, 2167730.98984309, //
    5894012.119121551, 1092390.5769728774, 2178955.4865668393,
    5878358.154470699, 1057683.5731240949, 2229981.5488072606,
    5883031.6085951235, 1079738.3504702253, 2209534.5837321137,
    5891933.51357073, 1049513.2079242107, 2198979.918472604,
  ]);

  test('the bounding sphere is the one Cesium computes', () {
    final sphere = boundingSphereOf(positions, 5);
    expect(sphere.center.x, closeTo(5891918.915199567, 1e-6));
    expect(sphere.center.y, closeTo(1055136.8630602898, 1e-6));
    expect(sphere.center.z, closeTo(2196213.8542107465, 1e-6));
    expect(sphere.radius, closeTo(41110.48475355422, 1e-6));
  });

  test('the horizon point is the one Cesium computes', () {
    final sphere = boundingSphereOf(positions, 5);
    final horizon = horizonPointOf(sphere.center, positions, 5)!;
    expect(horizon.x, closeTo(0.9242791099404892, 1e-12));
    expect(horizon.y, closeTo(0.1655217891982364, 1e-12));
    expect(horizon.z, closeTo(0.3456842211715134, 1e-12));
  });

  test('points on opposite sides of the earth have no horizon point', () {
    final around = Float64List.fromList([
      equatorialRadius, 0, 0, //
      -equatorialRadius, 0, 0,
    ]);
    expect(horizonPointOf((x: 0, y: 1, z: 0), around, 2), isNull);
  });

  test('normals are packed the way Cesium packs them', () {
    (int, int) packed(double x, double y, double z) {
      final both = encodeNormal(x, y, z);
      return (both & 0xff, both >> 8);
    }

    expect(packed(1, 2, 3), (149, 170));
    expect(packed(-1, 2, -3), (42, 234));
    expect(packed(3, -1, -0.5), (227, 85));
    expect(packed(0, 0, 1), (128, 128));
    expect(packed(0, 0, -1), (255, 255));
  });
}
