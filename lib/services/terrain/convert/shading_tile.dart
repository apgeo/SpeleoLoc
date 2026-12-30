import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:speleoloc/services/terrain/convert/earth_geometry.dart';
import 'package:speleoloc/services/terrain/convert/ground_grid.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// Draws the shaded relief picture of one source tile: light from the
/// north-west, colours by height, the sea in one blue.
///
/// Uses that tile's heights alone. The slope of a pixel on the border is
/// measured on one side only, which nobody sees, and in return the same tile
/// gives the same picture in every area.
class ShadingTile {
  static const int _size = sourceTileSize;
  static const int _shades = 25;

  /// Upper height limit of each colour, in metres; the last has none.
  static const List<int> _limits = [
    100, 200, 350, 500, 700, 900, 1200, 1600, 2200, //
  ];
  static const List<(int, int, int)> _colours = [
    (112, 150, 100),
    (124, 158, 102),
    (142, 168, 108),
    (162, 178, 116),
    (182, 184, 128),
    (188, 174, 126),
    (178, 156, 120),
    (170, 150, 128),
    (178, 168, 156),
    (194, 187, 178),
  ];
  static const (int, int, int) _seaColour = (92, 134, 164);
  static final int _sea = _colours.length * _shades;

  static final Uint8List _palette = _makePalette();

  // One filter byte before each row of pixels, as PNG has it.
  final Uint8List _rows = Uint8List((_size + 1) * _size);

  Uint8List? _seaPicture;

  /// The picture where there is no height tile, because all of it is sea.
  Uint8List get seaPicture {
    final known = _seaPicture;
    if (known != null) return known;
    for (var row = 0; row < _size; row++) {
      final start = row * (_size + 1) + 1;
      _rows.fillRange(start, start + _size, _sea);
    }
    return _seaPicture = _png();
  }

  /// A PNG of [heights], the tile [id] as `decodeTerrariumTile` returns it.
  Uint8List draw(SourceTileId id, Float32List heights) {
    const last = _size - 1;
    // The light stands 45° high.
    const lightAcross = 0.5, lightUp = math.sqrt1_2;
    var out = 0;
    for (var row = 0; row < _size; row++) {
      _rows[out++] = 0; // no filter
      final pixel = _metresPerPixel(id, row);
      final north = (row > 0 ? row - 1 : row) * _size;
      final south = (row < last ? row + 1 : row) * _size;
      final here = row * _size;
      final perNorth = _size / ((south - north) * pixel);
      for (var col = 0; col < _size; col++) {
        final h = heights[here + col];
        if (h == 0) {
          _rows[out++] = _sea;
          continue;
        }
        final west = col > 0 ? col - 1 : col;
        final east = col < last ? col + 1 : col;
        final eastward =
            (heights[here + east] - heights[here + west]) /
            ((east - west) * pixel);
        final northward =
            (heights[north + col] - heights[south + col]) * perNorth;
        final light =
            (lightAcross * (eastward - northward) + lightUp) /
            math.sqrt(eastward * eastward + northward * northward + 1);
        final shade = light <= 0 ? 0 : (light * (_shades - 1)).round();
        _rows[out++] = _band(h) * _shades + shade;
      }
    }
    return _png();
  }

  static int _band(double height) {
    var band = 0;
    while (band < _limits.length && height >= _limits[band]) {
      band++;
    }
    return band;
  }

  static double _metresPerPixel(SourceTileId id, int row) {
    final world = _size << id.z;
    final down = (id.y * _size + row + 0.5) / world;
    final y = math.pi * (1 - 2 * down);
    // cos(latitude) = 1 / cosh(y)
    final cosLatitude = 2 / (math.exp(y) + math.exp(-y));
    return 2 * math.pi * equatorialRadius * cosLatitude / world;
  }

  static Uint8List _makePalette() {
    final palette = Uint8List((_sea + 1) * 3);
    var out = 0;
    for (final (r, g, b) in _colours) {
      for (var shade = 0; shade < _shades; shade++) {
        final bright = 0.45 + 0.7 * shade / (_shades - 1);
        for (final channel in [r, g, b]) {
          palette[out++] = math.min(255, (channel * bright).round());
        }
      }
    }
    final (r, g, b) = _seaColour;
    palette.setAll(out, [r, g, b]);
    return palette;
  }

  /// Written here and not with the `image` package, whose compression is
  /// Dart code and takes many times longer than the platform's.
  Uint8List _png() {
    final header = ByteData(13)
      ..setUint32(0, _size)
      ..setUint32(4, _size)
      ..setUint8(8, 8) // bits per pixel
      ..setUint8(9, 3); // colours from a palette
    final out = BytesBuilder(copy: false)
      ..add(const [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
    _addChunk(out, 'IHDR', header.buffer.asUint8List());
    _addChunk(out, 'PLTE', _palette);
    _addChunk(out, 'IDAT', zlib.encode(_rows));
    _addChunk(out, 'IEND', const []);
    return out.takeBytes();
  }

  static void _addChunk(BytesBuilder out, String type, List<int> data) {
    final body = Uint8List(4 + data.length)
      ..setAll(0, type.codeUnits)
      ..setAll(4, data);
    final around = ByteData(8)
      ..setUint32(0, data.length)
      ..setUint32(4, getCrc32(body));
    out
      ..add(Uint8List.sublistView(around, 0, 4))
      ..add(body)
      ..add(Uint8List.sublistView(around, 4, 8));
  }
}
