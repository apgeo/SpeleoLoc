import 'dart:collection';
import 'dart:typed_data';

import 'package:speleoloc/services/terrain/convert/converted_tile.dart';
import 'package:speleoloc/services/terrain/convert/ground_grid.dart';
import 'package:speleoloc/services/terrain/convert/mesh_heights.dart';
import 'package:speleoloc/services/terrain/convert/quantized_mesh.dart';
import 'package:speleoloc/services/terrain/convert/quantized_mesh_writer.dart';
import 'package:speleoloc/services/terrain/convert/server_ground_plan.dart';
import 'package:speleoloc/services/terrain/convert/shading_tile.dart';
import 'package:speleoloc/services/terrain/convert/terrain_mesher.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// Makes the tiles of one area out of ready-made ground, on the isolate it is
/// called from.
class ServerGroundConversion {
  /// [read] gives the file of a tile that was fetched, or null for one the
  /// source turned out not to have.
  ServerGroundConversion({
    required Uint8List? Function(GroundTileId id) read,
    required double heightOffsetM,
  }) : _read = read,
       _offsetM = heightOffsetM,
       _heights = MeshHeights(offsetM: heightOffsetM);

  final Uint8List? Function(GroundTileId id) _read;
  final double _offsetM;
  final MeshHeights _heights;
  final ShadingTile _shading = ShadingTile();

  /// Neighbouring pictures are made from the same tiles. The one used last
  /// comes last.
  final LinkedHashMap<GroundTileId, QuantizedMesh?> _held = LinkedHashMap();
  static const int _mostHeld = 64;

  /// Many times what so many usual tiles have. One may be a hundred times as
  /// large, and in memory takes several times its file.
  static const int _mostHeldBytes = 8 * 1024 * 1024;
  int _heldBytes = 0;

  QuantizedMesh? _mesh(GroundTileId id) {
    final known = _held.containsKey(id);
    final mesh = known ? _held.remove(id) : _readMesh(id);
    _held[id] = mesh;
    if (!known) _heldBytes += mesh?.fileBytes ?? 0;
    while (_held.length > _mostHeld ||
        (_heldBytes > _mostHeldBytes && _held.length > 1)) {
      _heldBytes -= _held.remove(_held.keys.first)?.fileBytes ?? 0;
    }
    return mesh;
  }

  QuantizedMesh? _readMesh(GroundTileId id) => switch (_read(id)) {
    final bytes? => QuantizedMesh.read(bytes),
    null => null,
  };

  /// Null where the source has no such tile after all.
  ///
  /// Except for the two halves of the world: the engine starts from both, and
  /// one that is missing is flat.
  ConvertedGround? ground(GroundTileId id) {
    if (_mesh(id) case final mesh?) {
      return ConvertedGround(id, mesh.toGround(id));
    }
    return id.z == 0 ? _flat(id) : null;
  }

  ConvertedGround _flat(GroundTileId id) {
    final heights = Float32List(GroundGrid.paddedSize * GroundGrid.paddedSize)
      ..fillRange(0, GroundGrid.paddedSize * GroundGrid.paddedSize, _offsetM);
    final file = QuantizedMeshWriter().write(
      GroundGrid(id),
      heights,
      TerrainMesher().mesh(id.z, heights),
    );
    return ConvertedGround(id, QuantizedMesh.read(file).toGround(id));
  }

  ConvertedPicture picture(SourceTileId id) {
    final heights = _heights.of(id, (tile) {
      final from = ServerGroundPlan.nearest(tile, (t) => _mesh(t) != null);
      return from == null ? null : (id: from, mesh: _mesh(from)!);
    });
    return ConvertedPicture(id, _shading.draw(id, heights));
  }
}
