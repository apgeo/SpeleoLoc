import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/services/map/mbtiles_reader.dart';
import 'package:speleoloc/services/map/mbtiles_registry.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory tempDir;
  late Directory targetDir;
  final registry = MbTilesRegistry();

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('mbtiles_registry_test');
    targetDir = Directory(p.join(tempDir.path, 'mbtiles'))
      ..createSync(recursive: true);
  });

  tearDown(() {
    tempDir.deleteSync(recursive: true);
  });

  String createMbTiles(
    String name, {
    String format = 'png',
    List<int> tileData = const [1, 2, 3],
  }) {
    final path = p.join(tempDir.path, name);
    final db = sqlite3.open(path);
    db.execute('CREATE TABLE metadata (name TEXT, value TEXT)');
    db.execute(
      'CREATE TABLE tiles (zoom_level INTEGER, tile_column INTEGER, '
      'tile_row INTEGER, tile_data BLOB)',
    );
    db.execute('INSERT INTO metadata (name, value) VALUES (?, ?)', [
      'format',
      format,
    ]);
    db.execute('INSERT INTO tiles VALUES (?, ?, ?, ?)', [
      0,
      0,
      0,
      Uint8List.fromList(tileData),
    ]);
    db.close();
    return path;
  }

  group('MbTilesRegistry.importIntoDirectory', () {
    test('copies a valid raster file and returns its descriptor', () async {
      final source = createMbTiles('map.mbtiles');
      final descriptor = await registry.importIntoDirectory(targetDir, source);

      expect(descriptor.fileName, 'map.mbtiles');
      expect(descriptor.metadata.isRaster, isTrue);
      expect(File(p.join(targetDir.path, 'map.mbtiles')).existsSync(), isTrue);
    });

    test('rejects a non-.mbtiles file', () async {
      final source = p.join(tempDir.path, 'notes.txt');
      File(source).writeAsStringSync('hello');

      expect(
        () => registry.importIntoDirectory(targetDir, source),
        throwsA(
          isA<MbTilesImportException>().having(
            (e) => e.error,
            'error',
            MbTilesImportError.wrongExtension,
          ),
        ),
      );
      expect(targetDir.listSync(), isEmpty);
    });

    test('rejects an unreadable .mbtiles file', () async {
      final source = p.join(tempDir.path, 'broken.mbtiles');
      File(source).writeAsBytesSync([0, 1, 2, 3, 4]); // not a sqlite db

      await expectLater(
        registry.importIntoDirectory(targetDir, source),
        throwsA(
          isA<MbTilesImportException>().having(
            (e) => e.error,
            'error',
            MbTilesImportError.notReadable,
          ),
        ),
      );
      expect(targetDir.listSync(), isEmpty);
    });

    test('throws alreadyExists when the target is present', () async {
      final source = createMbTiles('map.mbtiles');
      await registry.importIntoDirectory(targetDir, source);

      await expectLater(
        registry.importIntoDirectory(targetDir, source),
        throwsA(
          isA<MbTilesImportException>().having(
            (e) => e.error,
            'error',
            MbTilesImportError.alreadyExists,
          ),
        ),
      );
    });

    test('overwrite replaces the existing file content', () async {
      final first = createMbTiles('map.mbtiles', tileData: [1, 1, 1]);
      await registry.importIntoDirectory(targetDir, first);

      // A different source file with the same base name.
      final secondDir = Directory(p.join(tempDir.path, 'v2'))..createSync();
      final secondSource = p.join(secondDir.path, 'map.mbtiles');
      File(
        createMbTiles('src2.mbtiles', tileData: [9, 9, 9]),
      ).copySync(secondSource);

      final descriptor = await registry.importIntoDirectory(
        targetDir,
        secondSource,
        overwrite: true,
      );
      expect(descriptor.fileName, 'map.mbtiles');
      expect(targetDir.listSync().whereType<File>().length, 1);
    });

    test('a copy that fails midway leaves no file behind', () async {
      final source = createMbTiles('map.mbtiles');
      final failing = MbTilesRegistry(
        copyFile: (from, to) async {
          File(to).writeAsBytesSync([1, 2, 3]);
          throw const FileSystemException('disk full');
        },
      );

      await expectLater(
        failing.importIntoDirectory(targetDir, source),
        throwsA(isA<FileSystemException>()),
      );
      expect(targetDir.listSync(), isEmpty, reason: 'no .mbtiles, no .part');
    });

    test('a failed overwrite keeps the existing file intact', () async {
      final source = createMbTiles('map.mbtiles', tileData: [7, 7, 7]);
      await registry.importIntoDirectory(targetDir, source);
      final target = File(p.join(targetDir.path, 'map.mbtiles'));
      final before = target.readAsBytesSync();

      final failing = MbTilesRegistry(
        copyFile: (from, to) async {
          File(to).writeAsBytesSync([1, 2, 3]);
          throw const FileSystemException('interrupted');
        },
      );
      await expectLater(
        failing.importIntoDirectory(targetDir, source, overwrite: true),
        throwsA(isA<FileSystemException>()),
      );

      expect(target.readAsBytesSync(), before);
      expect(targetDir.listSync().map((e) => p.basename(e.path)), [
        'map.mbtiles',
      ]);
    });

    test('overwrite under an open reader keeps that reader readable and '
        'reports the replace', () async {
      final first = createMbTiles('map.mbtiles', tileData: [1, 1, 1]);
      await registry.importIntoDirectory(targetDir, first);
      final target = p.join(targetDir.path, 'map.mbtiles');
      final openReader = MbTilesReader.open(target);
      addTearDown(openReader.dispose);

      final changes = <MbTilesFileChange>[];
      final sub = registry.changes.listen(changes.add);
      addTearDown(sub.cancel);

      final secondDir = Directory(p.join(tempDir.path, 'v2'))..createSync();
      final secondSource = p.join(secondDir.path, 'map.mbtiles');
      File(
        createMbTiles('src2.mbtiles', tileData: [9, 9, 9]),
      ).copySync(secondSource);
      await registry.importIntoDirectory(
        targetDir,
        secondSource,
        overwrite: true,
      );
      await Future<void>.delayed(Duration.zero);

      expect(openReader.tile(0, 0, 0), [1, 1, 1], reason: 'old content');
      final fresh = MbTilesReader.open(target);
      addTearDown(fresh.dispose);
      expect(fresh.tile(0, 0, 0), [9, 9, 9]);
      expect(changes.map((c) => (c.path, c.removed)), [(target, false)]);
    });

    test('integer metadata values are read as text', () async {
      final path = p.join(tempDir.path, 'ints.mbtiles');
      final db = sqlite3.open(path);
      db.execute('CREATE TABLE metadata (name TEXT, value)');
      db.execute(
        'CREATE TABLE tiles (zoom_level INTEGER, tile_column INTEGER, '
        'tile_row INTEGER, tile_data BLOB)',
      );
      db.execute("INSERT INTO metadata VALUES ('minzoom', 3), ('maxzoom', 12)");
      db.close();

      final descriptor = await registry.importIntoDirectory(targetDir, path);
      expect(descriptor.metadata.minZoom, 3);
      expect(descriptor.metadata.maxZoom, 12);
    });

    test('imports a vector file but flags it as non-raster', () async {
      final source = createMbTiles('vec.mbtiles', format: 'pbf');
      final descriptor = await registry.importIntoDirectory(targetDir, source);
      expect(descriptor.metadata.isRaster, isFalse);
      expect(File(p.join(targetDir.path, 'vec.mbtiles')).existsSync(), isTrue);
    });
  });

  test('a scan removes a .part file no import is writing', () async {
    createMbTiles('kept.mbtiles');
    File(
      p.join(tempDir.path, 'kept.mbtiles'),
    ).copySync(p.join(targetDir.path, 'kept.mbtiles'));
    final leftover = File(p.join(targetDir.path, 'cut.mbtiles.part'))
      ..writeAsBytesSync([1, 2, 3]);

    final found = await _DirectoryRegistry(targetDir).scan();

    expect(found.map((d) => d.fileName), ['kept.mbtiles']);
    expect(leftover.existsSync(), isFalse);
  });
}

/// Scans a test folder instead of the app documents directory, which needs
/// the path_provider platform channel.
class _DirectoryRegistry extends MbTilesRegistry {
  _DirectoryRegistry(this.dir);

  final Directory dir;

  @override
  Future<Directory> ensureDirectory() async => dir;
}
