// The mesh in this file is a port of Martini, https://github.com/mapbox/martini
//
// ISC License
//
// Copyright (c) 2019, Mapbox
//
// Permission to use, copy, modify, and/or distribute this software for any
// purpose with or without fee is hereby granted, provided that the above
// copyright notice and this permission notice appear in all copies.
//
// THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES WITH
// REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF MERCHANTABILITY
// AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY SPECIAL, DIRECT,
// INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES WHATSOEVER RESULTING FROM
// LOSS OF USE, DATA OR PROFITS, WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR
// OTHER TORTIOUS ACTION, ARISING OUT OF OR IN CONNECTION WITH THE USE OR
// PERFORMANCE OF THIS SOFTWARE.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:speleoloc/services/terrain/convert/earth_geometry.dart';
import 'package:speleoloc/services/terrain/convert/ground_grid.dart';

/// Chooses the triangles of a ground tile: many where the ground is rough,
/// few where it is even (right-triangulated irregular network).
///
/// Keeps its work arrays between tiles; one instance serves one tile at a
/// time.
class TerrainMesher {
  TerrainMesher() {
    for (var i = 0; i < _triangleCount; i++) {
      var id = i + 2;
      var ax = 0, ay = 0, bx = 0, by = 0, cx = 0, cy = 0;
      if (id & 1 != 0) {
        bx = by = cx = _last; // bottom-left triangle
      } else {
        ax = ay = cy = _last; // top-right triangle
      }
      while ((id >>= 1) > 1) {
        final mx = (ax + bx) >> 1, my = (ay + by) >> 1;
        if (id & 1 != 0) {
          bx = ax;
          by = ay;
          ax = cx;
          ay = cy;
        } else {
          ax = bx;
          ay = by;
          bx = cx;
          by = cy;
        }
        cx = mx;
        cy = my;
      }
      _corners[i * 4] = ax;
      _corners[i * 4 + 1] = ay;
      _corners[i * 4 + 2] = bx;
      _corners[i * 4 + 3] = by;
    }
  }

  static const int _size = GroundGrid.size;
  static const int _last = _size - 1;
  static const int _triangleCount = _last * _last * 2 - 2;
  static const int _parentCount = _triangleCount - _last * _last;

  /// Below this level a tile is so wide that a few large triangles would cut
  /// deep through the curve of the earth.
  static const int _firstAdaptiveLevel = 9;

  /// The long edge's ends for every triangle of the full subdivision.
  final Uint16List _corners = Uint16List(_triangleCount * 4);
  final Float32List _heights = Float32List(_size * _size);
  final Float32List _errors = Float32List(_size * _size);
  final Uint16List _triangles = Uint16List(_last * _last * 2 * 3);
  int _length = 0;

  /// The height error Cesium assumes for a tile of [level], in metres; it
  /// decides from it when to load the finer tiles.
  static double geometricError(int level) =>
      equatorialRadius * 2 * math.pi * 0.25 / (_size * 2) / (1 << level);

  /// The triangles of a tile of [level] over the padded [heights] of a
  /// [GroundGrid]: three point numbers each (row × 65 + column, without the
  /// padding), in no particular turning direction. The list is a view that
  /// the next call overwrites.
  Uint16List mesh(int level, Float32List heights) {
    _length = 0;
    if (level < _firstAdaptiveLevel) {
      _regular();
    } else {
      for (var row = 0; row < _size; row++) {
        final start = (row + 1) * GroundGrid.paddedSize + 1;
        _heights.setRange(row * _size, (row + 1) * _size, heights, start);
      }
      _measureErrors();
      final allowed = geometricError(level) / 4;
      _split(0, 0, _last, _last, _last, 0, allowed);
      _split(_last, _last, 0, 0, 0, _last, allowed);
    }
    return Uint16List.sublistView(_triangles, 0, _length);
  }

  void _regular() {
    for (var row = 0; row < _last; row += 2) {
      for (var col = 0; col < _last; col += 2) {
        final a = row * _size + col;
        _emit(a, a + 2 * _size, a + 2);
        _emit(a + 2, a + 2 * _size, a + 2 * _size + 2);
      }
    }
  }

  void _emit(int a, int b, int c) {
    _triangles[_length++] = a;
    _triangles[_length++] = b;
    _triangles[_length++] = c;
  }

  /// For each point, how far off the ground would be if it were left out,
  /// smallest triangles first so that a parent includes its children.
  void _measureErrors() {
    _errors.fillRange(0, _errors.length, 0);
    for (var i = _triangleCount - 1; i >= 0; i--) {
      final ax = _corners[i * 4], ay = _corners[i * 4 + 1];
      final bx = _corners[i * 4 + 2], by = _corners[i * 4 + 3];
      final mx = (ax + bx) >> 1, my = (ay + by) >> 1;
      final cx = mx + my - ay, cy = my + ax - mx;

      final between =
          (_heights[ay * _size + ax] + _heights[by * _size + bx]) / 2;
      final middle = my * _size + mx;
      var error = math.max(_errors[middle], (between - _heights[middle]).abs());
      if (i < _parentCount) {
        final left = ((ay + cy) >> 1) * _size + ((ax + cx) >> 1);
        final right = ((by + cy) >> 1) * _size + ((bx + cx) >> 1);
        error = math.max(error, math.max(_errors[left], _errors[right]));
      }
      _errors[middle] = error;
    }
  }

  void _split(int ax, int ay, int bx, int by, int cx, int cy, double allowed) {
    final mx = (ax + bx) >> 1, my = (ay + by) >> 1;
    if ((ax - cx).abs() + (ay - cy).abs() > 1 &&
        _errors[my * _size + mx] > allowed) {
      _split(cx, cy, ax, ay, mx, my, allowed);
      _split(bx, by, cx, cy, mx, my, allowed);
    } else {
      _emit(ay * _size + ax, by * _size + bx, cy * _size + cx);
    }
  }
}
