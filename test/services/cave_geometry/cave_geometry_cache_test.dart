import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/cave_geometry/cave_geometry_cache.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry_exception.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry_reader.dart';
import 'package:speleoloc/services/cave_geometry/walls_glb_writer.dart';
import 'package:speleoloc/services/cave_model/survey_model_format.dart';

/// The cache over the invented surveys of test_data/cave_models.
void main() {
  late Directory base;
  late Directory folder;
  late CaveGeometryCache cache;

  setUp(() async {
    base = await Directory.systemTemp.createTemp('cave_geometry_');
    folder = Directory('${base.path}/cache');
    cache = CaveGeometryCache(directory: () async => folder);
  });
  tearDown(() => base.delete(recursive: true));

  final lox = File('test_data/cave_models/test_surface.lox');
  final survex = File('test_data/cave_models/test_surface.3d');

  List<Object> describe(SurveyCentreline line) => [
    for (final s in line.stations)
      [s.name, s.position, s.isEntrance, s.isSurface, s.isAnonymous],
    for (final l in line.legs)
      [l.from, l.to, l.isSurface, l.isDuplicate, l.isSplay],
    line.origin,
  ];
  Set<String> names() => {
    for (final file in folder.listSync()) file.uri.pathSegments.last,
  };

  test('an entry gives back what the survey file holds', () async {
    final read = readSurveyGeometry(
      lox.readAsBytesSync(),
      SurveyModelFormat.lox,
    );
    final hash = '${sha256.convert(lox.readAsBytesSync())}';

    final made = await cache.open(lox, SurveyModelFormat.lox);
    final written = File('${folder.path}/$hash.line').lastModifiedSync();
    final held = await cache.open(lox, SurveyModelFormat.lox);

    expect(names(), {'$hash.line', '$hash.glb'});
    expect(File('${folder.path}/$hash.line').lastModifiedSync(), written);
    for (final cave in [made, held]) {
      expect(cave.sha256Hex, hash);
      expect(describe(cave.centreline), describe(read.centreline));
      expect(cave.wallTriangles, read.walls.triangleCount);
      expect(cave.wallsTooLarge, isFalse);
      expect(
        cave.wallsGlb!.readAsBytesSync(),
        writeWallsGlb(read.walls, read.centreline.origin),
      );
    }
  });

  test('a second opening does not read the survey file as a survey', () async {
    await cache.open(lox, SurveyModelFormat.lox);
    // The wrong reader would refuse the file if it were asked.
    final held = await cache.open(lox, SurveyModelFormat.survex3d);
    expect(held.wallTriangles, greaterThan(0));
  });

  test('a file without walls has none to draw', () async {
    for (var i = 0; i < 2; i++) {
      final cave = await cache.open(survex, SurveyModelFormat.survex3d);
      expect(cave.wallsGlb, isNull);
      expect(cave.wallsTooLarge, isFalse);
    }
    expect(names().single, endsWith('.line'));
  });

  test('too many triangles leave the line, and say so', () async {
    final triangles = (await cache.open(
      lox,
      SurveyModelFormat.lox,
    )).wallTriangles;
    folder.deleteSync(recursive: true);
    final small = CaveGeometryCache(
      directory: () async => folder,
      maxWallTriangles: triangles - 1,
    );
    for (var i = 0; i < 2; i++) {
      final cave = await small.open(lox, SurveyModelFormat.lox);
      expect(cave.wallsGlb, isNull);
      expect(cave.wallsTooLarge, isTrue);
      expect(cave.wallTriangles, triangles);
      expect(cave.centreline.legs, isNotEmpty);
    }
    expect(names().single, endsWith('.line'));
    // A larger limit later makes the walls after all.
    expect((await cache.open(lox, SurveyModelFormat.lox)).wallsGlb, isNotNull);
  });

  test('a spoilt entry is made again', () async {
    final first = await cache.open(lox, SurveyModelFormat.lox);
    final line = File('${folder.path}/${first.sha256Hex}.line');
    final whole = line.readAsBytesSync();
    final spoils = <void Function()>[
      () => line.writeAsBytesSync(whole.sublist(0, whole.length - 1)),
      () => line.writeAsBytesSync([...whole]..[4] = 99), // another version
      () => line.writeAsBytesSync(const []),
      () => first.wallsGlb!.deleteSync(),
    ];
    for (final spoil in spoils) {
      spoil();
      final cave = await cache.open(lox, SurveyModelFormat.lox);
      expect(describe(cave.centreline), describe(first.centreline));
      expect(cave.wallsGlb!.existsSync(), isTrue);
      expect(line.readAsBytesSync(), whole);
    }
  });

  test('a damaged file leaves no entry', () async {
    final cut = File('${base.path}/cut.lox')
      ..writeAsBytesSync(lox.readAsBytesSync().sublist(0, 900));
    await expectLater(
      cache.open(cut, SurveyModelFormat.lox),
      throwsA(isA<SurveyGeometryException>()),
    );
    expect(folder.existsSync(), isFalse);
    // And does not stop the next one.
    expect(await cache.open(lox, SurveyModelFormat.lox), isNotNull);
  });

  test('two openings at once end in one whole entry', () async {
    final caves = await Future.wait([
      for (var i = 0; i < 4; i++) cache.open(lox, SurveyModelFormat.lox),
    ]);
    expect(names(), hasLength(2));
    for (final cave in caves) {
      expect(describe(cave.centreline), describe(caves.first.centreline));
    }
  });
}
