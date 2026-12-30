import 'dart:math' as math;
import 'dart:typed_data';

import 'package:speleoloc/services/terrain/convert/earth_geometry.dart';
import 'package:speleoloc/services/terrain/convert/ground_grid.dart';

/// Writes a ground tile as "quantized-mesh" 1.0 with vertex normals, the
/// terrain format CesiumJS reads.
///
/// Keeps its work arrays between tiles; one instance serves one tile at a
/// time.
class QuantizedMeshWriter {
  static const int _size = GroundGrid.size;
  static const int _points = _size * _size;
  static const int _headerBytes = 88;
  static const int _normalsExtension = 1;
  static const int _full = 32767;

  /// Point number → vertex number, −1 while unused.
  final Int16List _vertexOf = Int16List(_points);

  /// Vertex number → point number.
  final Uint16List _pointOf = Uint16List(_points);
  final Uint16List _indices = Uint16List((_size - 1) * (_size - 1) * 2 * 3);
  final Float64List _positions = Float64List(_points * 3);
  final Uint16List _normals = Uint16List(_points);
  int _vertexCount = 0;

  /// The file for [grid] with its padded [heights] and the [triangles] that
  /// a `TerrainMesher` chose. Not compressed.
  Uint8List write(GroundGrid grid, Float32List heights, Uint16List triangles) {
    _orderVertices(triangles);
    _placeVertices(grid, heights);

    final n = _vertexCount;
    var low = double.infinity, high = double.negativeInfinity;
    for (var i = 0; i < n; i++) {
      final h = heights[_padded(_pointOf[i])];
      low = math.min(low, h);
      high = math.max(high, h);
    }
    final sphere = boundingSphereOf(_positions, n);
    final horizon =
        horizonPointOf(sphere.center, _positions, n) ?? _farAbove(grid);

    final edges = _edgeVertices();
    final edgeCount = edges.fold(0, (sum, e) => sum + e.length);
    final out = _Output(
      _headerBytes +
          4 +
          6 * n + // vertices
          4 +
          2 * triangles.length +
          4 * 4 +
          2 * edgeCount +
          5 +
          2 * n, // normals
    );

    out
      ..vector(sphere.center)
      ..float32(low)
      ..float32(high)
      ..vector(sphere.center)
      ..float64(sphere.radius)
      ..vector(horizon)
      ..uint32(n);
    out.differences(n, (i) => _along(_pointOf[i] % _size));
    out.differences(n, (i) => _along(_size - 1 - _pointOf[i] ~/ _size));
    final scale = high > low ? _full / (high - low) : 0.0;
    out.differences(
      n,
      (i) => ((heights[_padded(_pointOf[i])] - low) * scale).round(),
    );

    // Each index is written as its distance below the highest so far, which
    // is why vertices are numbered in the order of first use.
    out.uint32(triangles.length ~/ 3);
    var next = 0;
    for (var i = 0; i < triangles.length; i++) {
      out.uint16(next - _indices[i]);
      if (_indices[i] == next) next++;
    }
    for (final edge in edges) {
      out.uint32(edge.length);
      edge.forEach(out.uint16);
    }
    out
      ..uint8(_normalsExtension)
      ..uint32(2 * n);
    for (var i = 0; i < n; i++) {
      out.uint16(_normals[i]);
    }
    return out.bytes;
  }

  /// Stands in for the horizon point of a tile too wide to have one: a point
  /// so far out above the tile's middle that the earth hides it only from
  /// where it hides that whole half of the world.
  ///
  /// It must not be the earth's centre, which is always hidden, nor stand
  /// above the centre of the bounding sphere, which for half the world is up
  /// to 50° off the middle. A tile that counts as hidden takes everything
  /// finer under it along, with no error anywhere.
  static EarthVector _farAbove(GroundGrid grid) {
    const middle = GroundGrid.paddedSize ~/ 2, far = 1e6;
    final longitude = grid.longitudes[middle],
        latitude = grid.latitudes[middle];
    return (
      x: far * math.cos(latitude) * math.cos(longitude),
      y: far * math.cos(latitude) * math.sin(longitude),
      z: far * math.sin(latitude),
    );
  }

  static int _along(int step) => (step * _full / (_size - 1)).round();

  /// The place of a point in the padded grid of heights.
  static int _padded(int point) =>
      (point ~/ _size + 1) * GroundGrid.paddedSize + point % _size + 1;

  /// Numbers the vertices in the order the triangles first use them and
  /// turns every triangle anticlockwise seen from above; Cesium does not draw
  /// the ones that turn the other way.
  void _orderVertices(Uint16List triangles) {
    _vertexOf.fillRange(0, _points, -1);
    _vertexCount = 0;
    for (var i = 0; i < triangles.length; i += 3) {
      final a = triangles[i];
      var b = triangles[i + 1], c = triangles[i + 2];
      final ax = a % _size, ay = a ~/ _size;
      // Rows count southwards, so the sign is the other way round.
      final turn =
          (b % _size - ax) * (c ~/ _size - ay) -
          (c % _size - ax) * (b ~/ _size - ay);
      if (turn > 0) (b, c) = (c, b);
      _indices[i] = _vertex(a);
      _indices[i + 1] = _vertex(b);
      _indices[i + 2] = _vertex(c);
    }
  }

  int _vertex(int point) {
    final known = _vertexOf[point];
    if (known >= 0) return known;
    _pointOf[_vertexCount] = point;
    return _vertexOf[point] = _vertexCount++;
  }

  /// Earth-centred positions and normals of all vertices.
  void _placeVertices(GroundGrid grid, Float32List heights) {
    const stride = GroundGrid.paddedSize;
    final sinLon = Float64List(_size), cosLon = Float64List(_size);
    final sinLat = Float64List(_size), cosLat = Float64List(_size);
    final normalRadius = Float64List(_size),
        meridianRadius = Float64List(_size);
    for (var i = 0; i < _size; i++) {
      sinLon[i] = math.sin(grid.longitudes[i + 1]);
      cosLon[i] = math.cos(grid.longitudes[i + 1]);
      final latitude = grid.latitudes[i + 1];
      sinLat[i] = math.sin(latitude);
      cosLat[i] = math.cos(latitude);
      final radii = curvatureRadii(latitude);
      normalRadius[i] = radii.normal;
      meridianRadius[i] = radii.meridian;
    }
    const squash =
        (polarRadius * polarRadius) / (equatorialRadius * equatorialRadius);
    final across = 2 * grid.stepRadians;

    for (var i = 0; i < _vertexCount; i++) {
      final point = _pointOf[i];
      final row = point ~/ _size, col = point % _size;
      final at = _padded(point);
      final h = heights[at];
      final sLon = sinLon[col], cLon = cosLon[col];
      final sLat = sinLat[row], cLat = cosLat[row];

      final flat = (normalRadius[row] + h) * cLat;
      _positions[i * 3] = flat * cLon;
      _positions[i * 3 + 1] = flat * sLon;
      _positions[i * 3 + 2] = (normalRadius[row] * squash + h) * sLat;

      // Slopes eastwards and northwards. At the poles east is nowhere.
      final eastward = cLat < 1e-9
          ? 0.0
          : (heights[at + 1] - heights[at - 1]) /
                (across * normalRadius[row] * cLat);
      final northward =
          (heights[at - stride] - heights[at + stride]) /
          (across * meridianRadius[row]);
      final length = math.sqrt(eastward * eastward + northward * northward + 1);
      final e = -eastward / length, n = -northward / length, u = 1 / length;
      _normals[i] = encodeNormal(
        -sLon * e - sLat * cLon * n + cLat * cLon * u,
        cLon * e - sLat * sLon * n + cLat * sLon * u,
        cLat * n + sLat * u,
      );
    }
  }

  /// Vertices on the west, south, east and north edge. Cesium hangs a skirt
  /// from them that covers the cracks between tiles, and sorts them itself.
  List<List<int>> _edgeVertices() {
    const last = _size - 1;
    final west = <int>[], south = <int>[], east = <int>[], north = <int>[];
    for (var i = 0; i < _vertexCount; i++) {
      final row = _pointOf[i] ~/ _size, col = _pointOf[i] % _size;
      if (col == 0) west.add(i);
      if (row == last) south.add(i);
      if (col == last) east.add(i);
      if (row == 0) north.add(i);
    }
    return [west, south, east, north];
  }
}

/// Little-endian output of a known length.
class _Output {
  _Output(int length) : _data = ByteData(length);

  final ByteData _data;
  int _at = 0;

  Uint8List get bytes {
    assert(_at == _data.lengthInBytes);
    return _data.buffer.asUint8List();
  }

  void uint8(int v) => _data.setUint8(_at++, v);

  void uint16(int v) {
    _data.setUint16(_at, v, Endian.little);
    _at += 2;
  }

  void uint32(int v) {
    _data.setUint32(_at, v, Endian.little);
    _at += 4;
  }

  void float32(double v) {
    _data.setFloat32(_at, v, Endian.little);
    _at += 4;
  }

  void float64(double v) {
    _data.setFloat64(_at, v, Endian.little);
    _at += 8;
  }

  void vector(EarthVector v) {
    float64(v.x);
    float64(v.y);
    float64(v.z);
  }

  /// [count] values, each as its difference from the one before, with the
  /// sign moved into the lowest bit ("zigzag").
  void differences(int count, int Function(int) value) {
    var before = 0;
    for (var i = 0; i < count; i++) {
      final v = value(i), d = v - before;
      uint16(((d << 1) ^ (d >> 31)) & 0xffff);
      before = v;
    }
  }
}
