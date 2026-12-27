import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

/// Writes a map file to [path] that covers [bounds] ('west,south,east,north')
/// and holds [picture] at tile 0/0/0 alone.
void writeInventedMbTiles(
  String path, {
  required Uint8List picture,
  String? bounds,
  int maxZoom = 12,
  String name = 'Invented map',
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
    db.execute('INSERT INTO tiles VALUES (0, 0, 0, ?)', [picture]);
  } finally {
    db.close();
  }
}
