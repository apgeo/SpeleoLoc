import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:speleoloc/services/cave_geometry/glb_layout.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';

/// Writes [walls] as a binary glTF with one node, `walls`, in metres about
/// [origin]: +X east, +Y up, −Z north, as the SilexGIS 3D engine expects.
///
/// The numbers go in as 32-bit floats. At a projected northing those are half
/// a metre apart, so [origin] is taken off before the rounding, not after.
Uint8List writeWallsGlb(SurveyWalls walls, SurveyPoint origin) {
  if (walls.triangleCount == 0) {
    throw ArgumentError('glTF has no way to write a mesh without triangles');
  }
  final indexBytes = walls.triangles.lengthInBytes;
  final vectorBytes = walls.vertexCount * 3 * Float32List.bytesPerElement;

  final positions = _positions(walls.positions, origin);
  final low = List.filled(3, double.infinity);
  final high = List.filled(3, -double.infinity);
  for (var i = 0; i < positions.length; i++) {
    low[i % 3] = math.min(low[i % 3], positions[i]);
    high[i % 3] = math.max(high[i % 3], positions[i]);
  }

  final json = <String, Object?>{
    'asset': {'version': '2.0', 'generator': 'SpeleoLoc'},
    'scene': 0,
    'scenes': [
      {
        'nodes': [0],
      },
    ],
    'nodes': [
      {'name': wallsNodeName, 'mesh': 0},
    ],
    'meshes': [
      {
        'primitives': [
          {
            'attributes': {'POSITION': 1, 'NORMAL': 2},
            'indices': 0,
            'material': 0,
          },
        ],
      },
    ],
    'materials': [
      {
        'name': 'cave',
        // Seen from inside as well as from outside.
        'doubleSided': true,
        'pbrMetallicRoughness': {
          // The colour the engine takes walls to have when it matches other
          // passages to them.
          'baseColorFactor': [0.72, 0.68, 0.62, 1.0],
          'metallicFactor': 0.0,
          'roughnessFactor': 1.0,
        },
      },
    ],
    'accessors': [
      {
        'bufferView': 0,
        'componentType': 5125, // unsigned int
        'count': walls.triangles.length,
        'type': 'SCALAR',
      },
      {
        'bufferView': 1,
        'componentType': 5126, // float
        'count': walls.vertexCount,
        'type': 'VEC3',
        'min': low,
        'max': high,
      },
      {
        'bufferView': 2,
        'componentType': 5126,
        'count': walls.vertexCount,
        'type': 'VEC3',
      },
    ],
    'bufferViews': [
      {
        'buffer': 0,
        'byteOffset': 0,
        'byteLength': indexBytes,
        'target': 34963, // element array buffer
      },
      {
        'buffer': 0,
        'byteOffset': indexBytes,
        'byteLength': vectorBytes,
        'target': 34962, // array buffer
      },
      {
        'buffer': 0,
        'byteOffset': indexBytes + vectorBytes,
        'byteLength': vectorBytes,
        'target': 34962,
      },
    ],
    'buffers': [
      {'byteLength': indexBytes + 2 * vectorBytes},
    ],
  };

  // The lists' own bytes are what glTF wants: it is little-endian, and so is
  // every processor the app runs on.
  return assembleGlb(utf8.encode(jsonEncode(json)), [
    Uint8List.sublistView(walls.triangles),
    Uint8List.sublistView(positions),
    Uint8List.sublistView(_normals(positions, walls.triangles)),
  ]);
}

Float32List _positions(Float64List source, SurveyPoint origin) {
  final result = Float32List(source.length);
  for (var i = 0; i < source.length; i += 3) {
    result[i] = source[i] - origin.x;
    result[i + 1] = source[i + 2] - origin.z;
    result[i + 2] = origin.y - source[i + 1];
  }
  return result;
}

/// One normal per vertex, each triangle at it counting by its area.
///
/// Written although glTF allows leaving them out: CesiumJS draws a mesh
/// without normals unlit, and an unlit cave is one flat patch of colour.
Float32List _normals(Float32List positions, Uint32List triangles) {
  final sums = Float64List(positions.length);
  for (var t = 0; t < triangles.length; t += 3) {
    final a = triangles[t] * 3;
    final b = triangles[t + 1] * 3;
    final c = triangles[t + 2] * 3;
    final abX = positions[b] - positions[a];
    final abY = positions[b + 1] - positions[a + 1];
    final abZ = positions[b + 2] - positions[a + 2];
    final acX = positions[c] - positions[a];
    final acY = positions[c + 1] - positions[a + 1];
    final acZ = positions[c + 2] - positions[a + 2];
    final x = abY * acZ - abZ * acY;
    final y = abZ * acX - abX * acZ;
    final z = abX * acY - abY * acX;
    for (final corner in [a, b, c]) {
      sums[corner] += x;
      sums[corner + 1] += y;
      sums[corner + 2] += z;
    }
  }
  final result = Float32List(positions.length);
  for (var i = 0; i < sums.length; i += 3) {
    final length = math.sqrt(
      sums[i] * sums[i] + sums[i + 1] * sums[i + 1] + sums[i + 2] * sums[i + 2],
    );
    if (length > 0) {
      result[i] = sums[i] / length;
      result[i + 1] = sums[i + 1] / length;
      result[i + 2] = sums[i + 2] / length;
    } else {
      // On no triangle with an area. glTF allows no zero normal.
      result[i + 1] = 1;
    }
  }
  return result;
}
