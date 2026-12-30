import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:speleoloc/services/terrain/convert/ground_grid.dart';
import 'package:speleoloc/services/terrain/convert/mesh_heights.dart';
import 'package:speleoloc/services/terrain/convert/quantized_mesh.dart';
import 'package:speleoloc/services/terrain/convert/shading_tile.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

import '../../../support/fake_server_ground.dart';

/// Pictures of ready-made ground against those made from a height tile of the
/// same invented hills.
void main() {
  const size = sourceTileSize;
  const picture = SourceTileId(12, 2331, 1470);

  /// The heights a height service would give for [id].
  Float32List pixels(SourceTileId id, double Function(double, double) height) {
    final heights = Float32List(size * size);
    final world = size << id.z;
    for (var row = 0; row < size; row++) {
      final y = math.pi * (1 - 2 * (id.y * size + row + 0.5) / world);
      final latitude = 2 * math.atan(math.exp(y)) - math.pi / 2;
      for (var col = 0; col < size; col++) {
        final longitude =
            2 * math.pi * (id.x * size + col + 0.5) / world - math.pi;
        heights[row * size + col] = height(longitude, latitude);
      }
    }
    return heights;
  }

  MeshUnder at(
    GroundTileId tile,
    double Function(double, double) height, {
    bool whole = true,
  }) => (
    id: tile,
    mesh: QuantizedMesh.read(inventedMesh(tile, height, whole: whole)),
  );

  double worst(Float32List a, Float32List b) {
    var most = 0.0;
    for (var i = 0; i < a.length; i++) {
      most = math.max(most, (a[i] - b[i]).abs());
    }
    return most;
  }

  test('the tiles under a picture are those its pixels lie on', () {
    final tiles = MeshHeights.tilesUnder(picture);
    expect({for (final t in tiles) t.z}, {13});
    expect(
      {for (final t in tiles) t.x},
      {for (var i = 0; i < 4; i++) picture.x * 4 + i},
    );
    // Coarse ones reach the poles, which web mercator does not.
    expect(MeshHeights.tilesUnder(const SourceTileId(0, 0, 0)), hasLength(8));
  });

  test(
    'heights and shading are those of the same ground from a height tile',
    () {
      final wanted = pixels(picture, inventedHills);
      final found = MeshHeights().of(picture, (t) => at(t, inventedHills));
      expect(worst(wanted, found), lessThan(0.5));

      final shading = ShadingTile();
      final a = img.decodePng(shading.draw(picture, wanted))!;
      final b = img.decodePng(shading.draw(picture, found))!;
      var differ = 0, far = 0;
      for (final pixel in a) {
        final other = b.getPixel(pixel.x, pixel.y);
        final by = (pixel.r - other.r).abs() + (pixel.g - other.g).abs();
        if (by > 0) differ++;
        if (by > 24) far++;
      }
      // One step of light where a slope lies on the line between two, and the
      // colour of the next band where a height does.
      expect(differ / a.length, lessThan(0.12));
      expect(far / a.length, lessThan(0.002));
    },
  );

  test('ground that counts from elsewhere gives the heights of the sea', () {
    final wanted = pixels(picture, inventedHills);
    final found = MeshHeights(
      offsetM: 41.5,
    ).of(picture, (t) => at(t, (lon, lat) => inventedHills(lon, lat) + 41.5));
    expect(worst(wanted, found), lessThan(0.5));
  });

  test('the sea is exactly 0 on a coast, where heights are rounded', () {
    double coast(double lon, double lat) =>
        math.max(0, 900 * math.sin(4000 * lon));
    double low(double lon, double lat) => coast(lon, lat) == 0
        // A hollow below the sea, so that 0 is none of the ends of the range.
        ? (math.sin(9000 * lat) > 0.95 ? -7.3 : 0)
        : coast(lon, lat);
    final wanted = pixels(picture, low);
    final found = MeshHeights().of(picture, (t) => at(t, low));
    var sea = 0, lost = 0;
    for (var i = 0; i < wanted.length; i++) {
      if (wanted[i] != 0) continue;
      sea++;
      if (found[i] != 0) lost++;
    }
    expect(sea, greaterThan(1000));
    // Along the shore a triangle has one foot on the land.
    expect(lost / sea, lessThan(0.03));
  });

  test('where finer ground is missing, that above it is read', () {
    const up = 3;
    final wanted = pixels(picture, (lon, lat) => 300 * math.sin(500 * lon));
    final found = MeshHeights().of(
      picture,
      (t) => at(
        GroundTileId(t.z - up, t.x >> up, t.y >> up),
        (lon, lat) => 300 * math.sin(500 * lon),
      ),
    );
    expect(worst(wanted, found), lessThan(0.5));
    expect(MeshHeights().of(picture, (_) => null), everyElement(0));
  });

  test('few large triangles leave no pixel out', () {
    final found = MeshHeights().of(
      picture,
      (t) => at(t, (lon, lat) => 500 + 100 * lat, whole: false),
    );
    expect(found.any((h) => h.isNaN), isFalse);
    expect(found.reduce(math.min), greaterThan(500));
  });
}
