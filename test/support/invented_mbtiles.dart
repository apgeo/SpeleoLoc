import 'dart:typed_data';

import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:sqlite3/sqlite3.dart';

/// Writes a map file to [path] that covers [bounds] ('west,south,east,north')
/// and holds [picture] at each tile of [at].
void writeInventedMbTiles(
  String path, {
  required Uint8List picture,
  String? bounds,
  int maxZoom = 12,
  String name = 'Invented map',
  Iterable<SourceTileId> at = const [SourceTileId(0, 0, 0)],
}) {
  final db = sqlite3.open(path);
  try {
    db.execute('''
      CREATE TABLE metadata (name TEXT, value TEXT);
      CREATE TABLE tiles (zoom_level INTEGER, tile_column INTEGER,
        tile_row INTEGER, tile_data BLOB);
    ''');
    final metadata = {
      'name': name,
      'format': 'png',
      'minzoom': '0',
      'maxzoom': '$maxZoom',
      'bounds': ?bounds,
    };
    for (final MapEntry(:key, :value) in metadata.entries) {
      db.execute('INSERT INTO metadata VALUES (?, ?)', [key, value]);
    }
    for (final tile in at) {
      // Rows from the south.
      final row = (1 << tile.z) - 1 - tile.y;
      db.execute('INSERT INTO tiles VALUES (?, ?, ?, ?)', [
        tile.z,
        tile.x,
        row,
        picture,
      ]);
    }
  } finally {
    db.close();
  }
}
