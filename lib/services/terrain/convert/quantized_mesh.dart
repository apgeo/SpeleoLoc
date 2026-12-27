import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:speleoloc/services/terrain/convert/earth_geometry.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// A ground tile somebody else made, read from its "quantized-mesh" 1.0 file.
///
/// The file comes from a network and goes on to the 3D engine, which trusts
/// it. So everything in it is checked here, and [read] throws a
/// [FormatException], and nothing else, for a file that is cut off, damaged
/// or made to do harm.
class QuantizedMesh {
  QuantizedMesh._(
    this._bytes,
    this.lowest,
    this.highest,
    this.across,
    this.up,
    this._heights,
    this.corners,
    this._meshEnd,
    this._normalsAt,
  );

  /// The full width and height of a tile in [across] and [up].
  static const int full = 32767;

  static const int _headerBytes = 88;
  static const int _normalsExtension = 1;

  /// No ground on earth is further from sea level, whatever it is counted
  /// from.
  static const double _mostMetres = 20000;

  final Uint8List _bytes;

  final double lowest;
  final double highest;

  /// By vertex: how far from the west edge, and from the south edge.
  final Uint16List across;
  final Uint16List up;
  final Uint16List _heights;

  /// Three vertices for each triangle.
  final List<int> corners;

  /// Where the extensions begin, and in them the normals, if any.
  final int _meshEnd;
  final int? _normalsAt;

  int get vertexCount => across.length;

  /// What the rounding in the file may have moved a height by.
  double get heightRounding => (highest - lowest) / full / 2;

  double heightOf(int vertex) =>
      lowest + (highest - lowest) * _heights[vertex] / full;

  /// How much of memory it takes grows with this.
  int get fileBytes => _bytes.length;

  /// Whether [read] takes [bytes] for a tile.
  static bool canRead(Uint8List bytes) {
    try {
      QuantizedMesh.read(bytes);
      return true;
    } on FormatException {
      return false;
    }
  }

  factory QuantizedMesh.read(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    var at = 0;
    void need(int count) {
      if (count > bytes.length - at) throw const FormatException('cut off');
    }

    int uint32() {
      need(4);
      final value = data.getUint32(at, Endian.little);
      at += 4;
      return value;
    }

    need(_headerBytes);
    double float64(int offset) => data.getFloat64(offset, Endian.little);
    final lowest = data.getFloat32(24, Endian.little);
    final highest = data.getFloat32(28, Endian.little);
    if (!(lowest >= -_mostMetres &&
            highest <= _mostMetres &&
            lowest <= highest) ||
        ![
          for (var o = 0; o < 24; o += 8) float64(o),
          for (var o = 32; o < _headerBytes; o += 8) float64(o),
        ].every((value) => value.isFinite) ||
        float64(56) < 0) {
      throw const FormatException('impossible header');
    }
    at = _headerBytes;

    final count = uint32();
    // Before anything is set aside for them.
    need(6 * count);
    if (count < 3) throw const FormatException('no surface');
    Uint16List coordinates() {
      final values = Uint16List(count);
      var value = 0;
      for (var i = 0; i < count; i++, at += 2) {
        final coded = data.getUint16(at, Endian.little);
        value += (coded >> 1) ^ -(coded & 1);
        if (value < 0 || value > full) {
          throw const FormatException('a point outside of the tile');
        }
        values[i] = value;
      }
      return values;
    }

    final across = coordinates(), up = coordinates(), heights = coordinates();

    final wide = count > 65536;
    if (wide) at += -at & 3;
    final width = wide ? 4 : 2;
    int index() {
      final value = wide
          ? data.getUint32(at, Endian.little)
          : data.getUint16(at, Endian.little);
      at += width;
      return value;
    }

    final triangles = uint32();
    need(3 * width * triangles);
    final corners = wide
        ? Uint32List(3 * triangles)
        : Uint16List(3 * triangles);
    var next = 0;
    for (var i = 0; i < corners.length; i++) {
      final below = index();
      final corner = next - below;
      if (corner < 0 || corner >= count) {
        throw const FormatException('no such point');
      }
      if (below == 0) next++;
      corners[i] = corner;
    }
    _checkSurface(across, up, corners);

    for (var edge = 0; edge < 4; edge++) {
      final length = uint32();
      need(width * length);
      for (var i = 0; i < length; i++) {
        if (index() >= count) throw const FormatException('no such point');
      }
    }

    final meshEnd = at;
    int? normalsAt;
    while (at < bytes.length) {
      need(1);
      final extension = data.getUint8(at++);
      final length = uint32();
      need(length);
      if (extension == _normalsExtension) {
        if (length != 2 * count) throw const FormatException('normals');
        normalsAt = at;
      }
      at += length;
    }
    return QuantizedMesh._(
      bytes,
      lowest,
      highest,
      across,
      up,
      heights,
      corners,
      meshEnd,
      normalsAt,
    );
  }

  /// The triangles must cover the tile once: a hole would show, and a mesh
  /// that lies over itself many times would keep the phone busy for hours.
  static void _checkSurface(Uint16List across, Uint16List up, List<int> of) {
    var twice = 0;
    for (var i = 0; i < of.length; i += 3) {
      final a = of[i], b = of[i + 1], c = of[i + 2];
      twice +=
          ((across[b] - across[a]) * (up[c] - up[a]) -
                  (across[c] - across[a]) * (up[b] - up[a]))
              .abs();
    }
    const tile = 2 * full * full;
    if ((twice - tile).abs() > tile ~/ 100) {
      throw const FormatException('does not cover its tile');
    }
  }

  /// The file to keep of it as tile [id], gzip-compressed: the mesh as it
  /// came, with normals and without any other extension. One of those lists
  /// further tiles of the source, which this phone does not have and the
  /// engine would ask for.
  Uint8List toGround(GroundTileId id) {
    final normals = switch (_normalsAt) {
      final at? => Uint8List.sublistView(_bytes, at, at + 2 * vertexCount),
      null => _uprightNormals(id),
    };
    final head = ByteData(5)
      ..setUint8(0, _normalsExtension)
      ..setUint32(1, normals.length, Endian.little);
    final out = BytesBuilder(copy: false)
      ..add(Uint8List.sublistView(_bytes, 0, _meshEnd))
      ..add(head.buffer.asUint8List())
      ..add(normals);
    return gzip.encode(out.takeBytes()) as Uint8List;
  }

  /// Even light for a tile that comes without normals. The engine is told
  /// that every tile has them, and would light this one from anywhere.
  Uint8List _uprightNormals(GroundTileId id) {
    final size = math.pi / GroundTileId.rowsAt(id.z);
    final normals = ByteData(2 * vertexCount);
    for (var i = 0; i < vertexCount; i++) {
      final longitude = -math.pi + (id.x + across[i] / full) * size;
      final latitude = -math.pi / 2 + (id.y + up[i] / full) * size;
      normals.setUint16(
        2 * i,
        encodeNormal(
          math.cos(latitude) * math.cos(longitude),
          math.cos(latitude) * math.sin(longitude),
          math.sin(latitude),
        ),
        Endian.little,
      );
    }
    return normals.buffer.asUint8List();
  }
}
