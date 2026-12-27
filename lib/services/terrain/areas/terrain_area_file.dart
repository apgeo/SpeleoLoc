import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:speleoloc/services/terrain/areas/ground_detail.dart';
import 'package:speleoloc/services/terrain/areas/server_ground.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/areas/terrain_source.dart';
import 'package:speleoloc/services/terrain/areas/terrain_tile_source.dart';
import 'package:speleoloc/services/terrain/convert/converted_tile.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:sqlite3/sqlite3.dart';

/// One area as a SQLite file: its ground, its pictures, and in `meta` what
/// is needed to use it without a network, credits included.
///
/// Calls block on the disk, so they belong on a worker isolate.
class TerrainAreaFile {
  TerrainAreaFile._(this._db, this.path);

  final Database _db;
  final String path;

  /// Raise when the tables, or what the tiles in them mean, change. Files of
  /// another version are never opened, only listed as to be downloaded again.
  static const int formatVersion = 1;

  /// Starts an empty file at [path], over whatever is there. It is of no use
  /// until [finish]: without a journal a write cut short may damage it.
  static TerrainAreaFile create(String path) {
    final file = File(path);
    if (file.existsSync()) file.deleteSync();
    final db = sqlite3.open(path);
    try {
      db
        ..execute('PRAGMA journal_mode = OFF')
        ..execute('PRAGMA synchronous = OFF')
        ..execute('PRAGMA user_version = $formatVersion')
        ..execute('BEGIN')
        ..execute('CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT)')
        ..execute(
          'CREATE TABLE ground (z INTEGER, x INTEGER, y INTEGER, '
          'data BLOB NOT NULL, PRIMARY KEY (z, x, y))',
        )
        ..execute(
          'CREATE TABLE pictures (z INTEGER, x INTEGER, y INTEGER, '
          'data BLOB NOT NULL, PRIMARY KEY (z, x, y))',
        );
      return TerrainAreaFile._(db, path);
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  /// Opens a finished file to read tiles from.
  static TerrainAreaFile open(String path) {
    final db = sqlite3.open(path, mode: OpenMode.readOnly);
    try {
      // Many areas may be open at once.
      db.execute('PRAGMA cache_size = -256');
      return TerrainAreaFile._(db, path);
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  /// What the file at [path] says of itself, or null when it is unfinished,
  /// of another version, not the area its name says, or unreadable.
  ///
  /// The tiles are counted in their index, which is small, so damage inside
  /// a tile goes unnoticed until [markDamaged]. With [thorough] every page is read as well.
  static TerrainAreaInfo? inspect(
    String path,
    TerrainAreaKey key, {
    bool thorough = false,
  }) {
    try {
      final db = sqlite3.open(path, mode: OpenMode.readOnly);
      try {
        return _inspect(db, key, thorough: thorough);
      } finally {
        db.close();
      }
    } on SqliteException {
      return null;
    } on FormatException {
      return null;
    }
  }

  static TerrainAreaInfo? _inspect(
    Database db,
    TerrainAreaKey key, {
    required bool thorough,
  }) {
    if (db.userVersion != formatVersion) return null;
    final meta = {
      for (final row in db.select('SELECT key, value FROM meta'))
        if (row case {'key': final String key, 'value': final String value})
          key: value,
    };
    if (meta['finished'] != 'true' ||
        meta['source'] != key.sourceId ||
        meta['detail'] != '${key.fullLevel}' ||
        meta['cell'] != '${key.cell.x}/${key.cell.y}' ||
        (meta['part'] ?? '') != key.partName) {
      return null;
    }
    final origin = switch (meta['origin']) {
      final text? => ServerGroundOrigin.fromJson(jsonDecode(text)),
      null => null,
    };
    if ((origin?.sourceId ?? TerrainSource.id) != key.sourceId) return null;
    final info = TerrainAreaInfo(
      created: DateTime.parse(meta['created'] ?? ''),
      credits: _creditsFrom(meta['credits'] ?? ''),
      groundTiles: int.parse(meta['ground_tiles'] ?? ''),
      pictureTiles: int.parse(meta['picture_tiles'] ?? ''),
      heightOffsetM: double.parse(meta['height_offset'] ?? ''),
      origin: origin,
      damaged: db.select('PRAGMA application_id').single.values.single != 0,
    );
    if (_count(db, 'ground') != info.groundTiles ||
        _count(db, 'pictures') != info.pictureTiles) {
      return null;
    }
    if (thorough) {
      final found = db.select('PRAGMA quick_check(1)').single.values.single;
      if (found != 'ok') return null;
    }
    return info;
  }

  /// How much ground of its own cell the area [key] at [path] has; null when
  /// it cannot be used or is damaged.
  static GroundDetail? detailAt(String path, TerrainAreaKey key) {
    final info = inspect(path, key);
    if (info == null || info.damaged) return null;
    try {
      final db = sqlite3.open(path, mode: OpenMode.readOnly);
      try {
        final cell = key.cell;
        final row = db
            .select(
              'SELECT count(*), max(z) FROM ground '
              'WHERE z >= ?1 AND x >> (z - ?1) = ?2 AND y >> (z - ?1) = ?3',
              [cell.z, cell.x, cell.y],
            )
            .single
            .values;
        return GroundDetail(tiles: row[0]! as int, level: row[1] as int? ?? 0);
      } finally {
        db.close();
      }
    } on SqliteException {
      return null;
    }
  }

  /// Makes [inspect] call the file at [path] damaged from now on, by a number
  /// SQLite keeps for the application and that is 0 in a new file. Not
  /// through SQLite, which may refuse to write to a file that is damaged.
  static void markDamaged(String path) {
    final file = File(path).openSync(mode: FileMode.append);
    try {
      file
        ..setPositionSync(_applicationIdOffset)
        ..writeFromSync(const [0, 0, 0, 1])
        ..flushSync();
    } finally {
      file.closeSync();
    }
  }

  /// Where SQLite's file format keeps `application_id`, four bytes long.
  static const int _applicationIdOffset = 68;

  static int _count(Database db, String table) =>
      db.select('SELECT count(*) FROM $table').single.values.single! as int;

  void add(ConvertedTile tile) {
    final (table, z, x, y) = switch (tile) {
      ConvertedGround(:final id) => ('ground', id.z, id.x, id.y),
      ConvertedPicture(:final id) => ('pictures', id.z, id.x, id.y),
    };
    _db.execute('INSERT INTO $table (z, x, y, data) VALUES (?, ?, ?, ?)', [
      z,
      x,
      y,
      tile.data,
    ]);
  }

  /// Marks the file complete and puts it on the disk. Nothing but [close]
  /// may follow.
  void finish(TerrainAreaKey key, TerrainAreaInfo info) {
    final meta = {
      'source': key.sourceId,
      'detail': '${key.fullLevel}',
      'cell': '${key.cell.x}/${key.cell.y}',
      if (key.part != null) 'part': key.partName,
      'created': info.created.toUtc().toIso8601String(),
      'credits': _creditsText(info.credits),
      'height_offset': '${info.heightOffsetM}',
      if (info.origin case final origin?) 'origin': jsonEncode(origin.toJson()),
      'ground_tiles': '${info.groundTiles}',
      'picture_tiles': '${info.pictureTiles}',
      'finished': 'true',
    };
    for (final MapEntry(:key, :value) in meta.entries) {
      _db.execute('INSERT INTO meta (key, value) VALUES (?, ?)', [key, value]);
    }
    _db.execute('COMMIT');
    // SQLite was told not to wait for the disk, tile by tile.
    final file = File(path).openSync(mode: FileMode.append);
    try {
      file.flushSync();
    } finally {
      file.closeSync();
    }
  }

  static String _creditsText(List<GroundCredit> credits) => jsonEncode([
    for (final c in credits)
      {'text': c.text, 'licence': c.licence, 'link': c.link},
  ]);

  /// Throws a [FormatException] rather than leave out a credit.
  static List<GroundCredit> _creditsFrom(String text) =>
      switch (jsonDecode(text)) {
        final List<dynamic> entries => [
          for (final entry in entries)
            if (entry case {
              'text': final String text,
              'licence': final String? licence,
              'link': final String? link,
            })
              (text: text, licence: licence, link: link)
            else
              throw const FormatException('not a credit'),
        ],
        _ => throw const FormatException('no credits'),
      };

  PreparedStatement? _groundTile;
  PreparedStatement? _pictureTile;

  PreparedStatement _tileStatement(String table) =>
      _db.prepare('SELECT data FROM $table WHERE z = ? AND x = ? AND y = ?');

  Uint8List? ground(GroundTileId id) =>
      _read(_groundTile ??= _tileStatement('ground'), id.z, id.x, id.y);

  Uint8List? picture(SourceTileId id) =>
      _read(_pictureTile ??= _tileStatement('pictures'), id.z, id.x, id.y);

  static Uint8List? _read(PreparedStatement tile, int z, int x, int y) =>
      tile.select([z, x, y]).firstOrNull?['data'] as Uint8List?;

  Iterable<GroundTileId> groundTiles() => [
    for (final row in _db.select('SELECT z, x, y FROM ground'))
      GroundTileId(row['z'] as int, row['x'] as int, row['y'] as int),
  ];

  int get picturesToZoom =>
      _db.select('SELECT max(z) FROM pictures').single.values.single as int? ??
      0;

  void close() {
    // A statement left open would keep the file open behind a closed database.
    _groundTile?.close();
    _pictureTile?.close();
    _db.close();
  }
}
