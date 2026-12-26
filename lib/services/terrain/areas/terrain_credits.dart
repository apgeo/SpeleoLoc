import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:speleoloc/services/terrain/areas/coverage_tile.dart';
import 'package:speleoloc/services/terrain/areas/download_cancel.dart';
import 'package:speleoloc/services/terrain/areas/terrain_download_problem.dart';
import 'package:speleoloc/services/terrain/areas/terrain_grid.dart';
import 'package:speleoloc/services/terrain/areas/terrain_http.dart';
import 'package:speleoloc/services/terrain/areas/terrain_source.dart';
import 'package:speleoloc/services/terrain/areas/terrain_tile_source.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// Asks the ground service whose surveys an area is made of. The answer is
/// kept with the area, since a link to it does not open in a cave.
class TerrainCredits {
  TerrainCredits(this._http);

  final TerrainHttp _http;

  /// The service itself first, then the surveys of [cell] and of the eight
  /// cells around it, which an area holds too.
  Future<List<GroundCredit>> of(
    GroundTileId cell,
    DownloadCancel cancel,
  ) async {
    final surveys = _surveysFrom(
      await _http.get(TerrainSource.surveys, cancel),
    );
    final here = await _surveysAt(cell, cancel);
    return [
      TerrainSource.credit,
      for (final MapEntry(key: name, value: credit) in surveys.entries)
        // Where the service does not say which ones, all are named: one too
        // many does no harm, one too few breaks its licence.
        if (here == null || here.contains(name)) credit,
    ];
  }

  Map<String, GroundCredit> _surveysFrom(Uint8List? bytes) {
    final surveys = <String, GroundCredit>{};
    if (_json(bytes) case final List<dynamic> entries) {
      for (final entry in entries) {
        if (entry case {
          'source': final String source,
          'name': final String name,
          'producer': final String producer,
          'license': final String licence,
          'website': final Object? website,
        }) {
          surveys[source] = (
            text: '$name, $producer',
            licence: licence,
            link: website is String ? website : null,
          );
        }
      }
    }
    if (surveys.isNotEmpty) return surveys;
    throw const TerrainDownloadException(
      TerrainDownloadProblem.service,
      'no list of surveys',
    );
  }

  static Object? _json(Uint8List? bytes) {
    if (bytes == null) return null;
    try {
      return jsonDecode(utf8.decode(bytes));
    } on FormatException {
      return null;
    }
  }

  /// Null when the service does not say, for any tile of the area. Empty in
  /// the open sea, where there are none.
  Future<Set<String>?> _surveysAt(
    GroundTileId cell,
    DownloadCancel cancel,
  ) async {
    final names = <String>{};
    for (final tile in _tilesAround(cell)) {
      final bytes = await _http.get(TerrainSource.surveysAt(tile), cancel);
      if (bytes == null) return null;
      // How the service says that no survey lies there.
      if (bytes.isEmpty) continue;
      final here = CoverageTile.surveysIn(bytes);
      if (here.isEmpty) return null;
      names.addAll(here);
    }
    return names;
  }

  /// A tile of this zoom is as wide as four cells.
  static const int _zoom = 8;

  static Set<SourceTileId> _tilesAround(GroundTileId cell) {
    const count = 1 << _zoom;
    int row(double latitude) {
      final limited = latitude.clamp(
        -TerrainGrid.maxLatitude,
        TerrainGrid.maxLatitude,
      );
      final s = math.sin(limited * math.pi / 180);
      final y = 0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi);
      return (y * count).floor();
    }

    final bounds = TerrainGrid.boundsOf(cell);
    const reach = 1.01;
    final edge = TerrainGrid.cellDegrees * reach;
    return {
      for (var x = cell.x - 1; x <= cell.x + 1; x++)
        for (
          var y = row(bounds.north + edge);
          y <= row(bounds.south - edge);
          y++
        )
          SourceTileId(_zoom, (x % TerrainGrid.columns) ~/ 4, y),
    };
  }
}
