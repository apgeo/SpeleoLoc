import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry_exception.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry_reader.dart';
import 'package:speleoloc/services/cave_model/survey_model_format.dart';

import 'lox_file.dart';

/// The invented surveys of test_data/cave_models, checked against what
/// Survex's `dump3d` lists for them and against the names both 3D viewers
/// report, and invented files for what those surveys do not hold.
void main() {
  Uint8List fixture(String name) =>
      File('test_data/cave_models/$name').readAsBytesSync();
  SurveyGeometry lox(String name) =>
      readSurveyGeometry(fixture('$name.lox'), SurveyModelFormat.lox);
  SurveyGeometry survex(String name) =>
      readSurveyGeometry(fixture('$name.3d'), SurveyModelFormat.survex3d);

  Matcher failsAs(SurveyGeometryFailure failure) => throwsA(
    isA<SurveyGeometryException>().having((e) => e.failure, 'failure', failure),
  );

  String at(SurveyPoint p) =>
      '${p.x.toStringAsFixed(2)} ${p.y.toStringAsFixed(2)} '
      '${p.z.toStringAsFixed(2)}';
  String leg(SurveyLeg leg) =>
      '${at(leg.from)} > ${at(leg.to)}'
      '${leg.isSurface ? ' SURFACE' : ''}'
      '${leg.isDuplicate ? ' DUPLICATE' : ''}'
      '${leg.isSplay ? ' SPLAY' : ''}';
  String node(SurveyStation station) =>
      '${at(station.position)} [${station.isAnonymous ? '' : station.name}]'
      '${station.isSurface ? ' SURFACE' : ''}'
      '${station.isEntrance ? ' ENTRANCE' : ''}'
      '${station.isAnonymous ? ' ANON' : ''}';

  /// `dump3d`'s listing in the words of [leg] and [node]. A point it calls
  /// SURFACE and UNDERGROUND is at the surface end of the cave, not a
  /// surface station.
  ({List<String> legs, List<String> nodes}) dumped(String text) {
    final legs = <String>[];
    final nodes = <String>[];
    var from = '';
    for (final line in const LineSplitter().convert(text)) {
      final parts = line.trim().split(' ');
      final flags = parts.skip(5).toSet();
      final to = parts.skip(1).take(3).join(' ');
      switch (parts.first) {
        case 'MOVE':
          from = to;
        case 'LINE':
          legs.add(
            [
              '$from > $to',
              for (final f in ['SURFACE', 'DUPLICATE', 'SPLAY'])
                if (flags.contains(f)) f,
            ].join(' '),
          );
          from = to;
        case 'NODE':
          nodes.add(
            [
              to,
              parts[4],
              if (flags.contains('SURFACE') && !flags.contains('UNDERGROUND'))
                'SURFACE',
              for (final f in ['ENTRANCE', 'ANON'])
                if (flags.contains(f)) f,
            ].join(' '),
          );
      }
    }
    return (legs: legs, nodes: nodes);
  }

  group('the .3d fixtures hold what dump3d lists', () {
    const listings = {
      'test_cave': '''
MOVE 0.00 0.00 0.00
LINE 5.12 0.00 -0.90 [test_cave.main]
LINE 11.24 -3.53 -4.20 [test_cave.main]
LINE 10.17 -4.82 -3.90 [test_cave.main] SPLAY
MOVE 11.24 -3.53 -4.20
LINE 12.59 -1.93 -4.02 [test_cave.main] SPLAY
MOVE 11.24 -3.53 -4.20
LINE 15.54 -7.83 -4.73 [test_cave.main]
LINE 16.00 -8.38 -0.69 [test_cave.main] SPLAY
MOVE 15.54 -7.83 -4.73
LINE 13.31 -8.64 -3.07 [test_cave.main] SPLAY
MOVE 15.54 -7.83 -4.73
LINE 18.23 -6.28 -3.60 [test_cave.main] SPLAY
MOVE 15.54 -7.83 -4.73
LINE 18.00 -14.60 -10.77 [test_cave.main]
LINE 18.59 -11.27 -9.87 [test_cave.side]
LINE 17.66 -5.98 -6.77 [test_cave.side]
LINE 19.29 -1.49 -7.19 [test_cave.side]
MOVE 18.00 -14.60 -10.77
LINE 16.53 -18.64 -10.77 [test_cave.main]
LINE 10.01 -24.11 -8.96 [test_cave.main]
NODE 0.00 0.00 0.00 [test_cave.main.0] UNDERGROUND ENTRANCE FIXED
NODE 5.12 0.00 -0.90 [test_cave.main.1] UNDERGROUND
NODE 11.24 -3.53 -4.20 [test_cave.main.2] UNDERGROUND
NODE 15.54 -7.83 -4.73 [test_cave.main.3] UNDERGROUND
NODE 18.00 -14.60 -10.77 [test_cave.main.4] UNDERGROUND
NODE 16.53 -18.64 -10.77 [test_cave.main.5] UNDERGROUND
NODE 10.01 -24.11 -8.96 [test_cave.main.6] UNDERGROUND
NODE 12.59 -1.93 -4.02 [] UNDERGROUND ANON WALL
NODE 10.17 -4.82 -3.90 [] UNDERGROUND ANON WALL
NODE 18.23 -6.28 -3.60 [] UNDERGROUND ANON WALL
NODE 13.31 -8.64 -3.07 [] UNDERGROUND ANON WALL
NODE 16.00 -8.38 -0.69 [] UNDERGROUND ANON WALL
NODE 18.00 -14.60 -10.77 [test_cave.side.0] UNDERGROUND
NODE 18.59 -11.27 -9.87 [test_cave.side.1] UNDERGROUND
NODE 17.66 -5.98 -6.77 [test_cave.side.2] UNDERGROUND
NODE 19.29 -1.49 -7.19 [test_cave.side.3] UNDERGROUND''',
      'test_surface': '''
MOVE 400000.00 5000000.00 800.00
LINE 399978.39 5000003.81 801.53 [test_surface.approach] SURFACE
LINE 399951.44 5000019.37 806.46 [test_surface.approach] SURFACE
MOVE 400000.00 5000000.00 800.00
LINE 400005.62 5000001.51 789.05 [test_surface.shaft]
LINE 400013.93 4999998.48 786.18 [test_surface.shaft]
LINE 400013.29 4999996.70 786.01 [test_surface.shaft] SPLAY
MOVE 400013.93 4999998.48 786.18
LINE 400014.74 5000000.70 786.59 [test_surface.shaft] SPLAY
MOVE 400013.93 4999998.48 786.18
LINE 400017.70 4999984.41 784.39 [test_surface.shaft] DUPLICATE
ERROR_INFO #legs 1, len 0.00m, E 0.18 H 0.00 V 0.00
MOVE 400017.70 4999984.41 784.39
LINE 400014.77 4999983.35 786.19 [test_surface.shaft] SPLAY
MOVE 400017.70 4999984.41 784.39
LINE 400013.93 4999998.48 786.18 [test_surface.shaft]
NODE 400000.00 5000000.00 800.00 [test_surface.shaft.0] SURFACE UNDERGROUND ENTRANCE FIXED
NODE 400005.62 5000001.51 789.05 [test_surface.shaft.1] UNDERGROUND
NODE 400013.93 4999998.48 786.18 [test_surface.shaft.2] UNDERGROUND
NODE 400017.70 4999984.41 784.39 [test_surface.shaft.3] UNDERGROUND
NODE 400014.74 5000000.70 786.59 [] UNDERGROUND ANON WALL
NODE 400013.29 4999996.70 786.01 [] UNDERGROUND ANON WALL
NODE 400014.77 4999983.35 786.19 [] UNDERGROUND ANON WALL
NODE 400000.00 5000000.00 800.00 [test_surface.approach.0] SURFACE UNDERGROUND
NODE 399978.39 5000003.81 801.53 [test_surface.approach.1] SURFACE
NODE 399951.44 5000019.37 806.46 [test_surface.approach.2] SURFACE''',
    };
    for (final MapEntry(key: name, value: listing) in listings.entries) {
      test(name, () {
        final line = survex(name).centreline;
        final expected = dumped(listing);
        expect(line.legs.map(leg), expected.legs);
        expect(line.stations.map(node), expected.nodes);
      });
    }
  });

  group('the .lox and the .3d of one survey hold the same', () {
    for (final name in ['test_cave', 'test_surface']) {
      test(name, () {
        final fromLox = lox(name).centreline;
        final from3d = survex(name).centreline;
        // Where a path above ground meets the cave, a .3d gives the path's own
        // station the flags of the cave's, and a .lox does not.
        const joint = '[test_surface.approach.0]';
        String alike(SurveyStation station) =>
            node(station).replaceFirst('$joint SURFACE', joint);
        expect(
          fromLox.stations.map(alike),
          unorderedEquals(from3d.stations.map(alike)),
        );
        // Therion walks the legs of a .3d as they join on, some backwards.
        String eitherWay(SurveyLeg l) {
          final back = SurveyLeg(
            from: l.to,
            to: l.from,
            isSurface: l.isSurface,
            isDuplicate: l.isDuplicate,
            isSplay: l.isSplay,
          );
          return ([leg(l), leg(back)]..sort()).first;
        }

        expect(
          fromLox.legs.map(eitherWay),
          unorderedEquals(from3d.legs.map(eitherWay)),
        );
      });
    }
  });

  test('a station is found by the name the 3D viewers report', () {
    // Listed by both viewers' host pages; they leave out stations above
    // ground and some that share a point with another.
    const caveNames = {
      'main': ['0', '1', '2', '3', '4', '5', '6'],
      'side': ['1', '2', '3'],
    };
    for (final cave in [lox('test_cave'), survex('test_cave')]) {
      for (final MapEntry(key: survey, value: stations) in caveNames.entries) {
        for (final station in stations) {
          final name = 'test_cave.$survey.$station';
          expect(cave.centreline.stationNamed(name)?.name, name);
        }
      }
      expect(
        at(cave.centreline.stationNamed('test_cave.side.3')!.position),
        '19.29 -1.49 -7.19',
      );
    }
    for (final cave in [lox('test_surface'), survex('test_surface')]) {
      expect(
        at(cave.centreline.stationNamed('test_surface.shaft.3')!.position),
        '400017.70 4999984.41 784.39',
      );
    }
    expect(lox('test_cave').centreline.stationNamed('test_cave.main.-'), null);
  });

  test('walls come from the .lox, the surface above them does not', () {
    // Seven and five pieces, as the files' own records count them.
    expect(lox('test_cave').walls.triangleCount, greaterThan(0));
    final walls = lox('test_surface').walls;
    expect(walls.triangleCount, greaterThan(0));
    for (var i = 2; i < walls.positions.length; i += 3) {
      expect(walls.positions[i], inInclusiveRange(783, 803));
    }
    expect(survex('test_cave').walls.triangleCount, 0);
  });

  test('the origin is the middle of the box around every point', () {
    // Worked out from the listing above: x from 399951.44 to 400017.70,
    // y from 4999983.35 to 5000019.37, z from 784.39 to 806.46.
    for (final cave in [lox('test_surface'), survex('test_surface')]) {
      final origin = cave.centreline.origin;
      expect(origin.x, closeTo(399984.57, 1e-6));
      expect(origin.y, closeTo(5000001.36, 1e-6));
      expect(origin.z, closeTo(795.425, 1e-6));
      expect(cave.centreline.max.z, closeTo(806.46, 1e-9));
    }
  });

  group('.lox', () {
    SurveyGeometry read(LoxFile file) =>
        readSurveyGeometry(file.bytes, SurveyModelFormat.lox);

    test('leaves out the root survey, and names the nameless by number', () {
      final file = LoxFile()
        ..chunk(1, [
          LoxRecord.survey(0, 'root', parent: 0),
          LoxRecord.survey(1, 'a', parent: 0),
          LoxRecord.survey(2, 'b', parent: 1),
        ])
        ..chunk(2, [
          LoxRecord.station(7, 'x', survey: 0),
          LoxRecord.station(8, 'y', survey: 2),
          LoxRecord.station(9, null, survey: 1),
          LoxRecord.station(10, 'ș.1', survey: 1),
        ])
        ..chunk(3, [LoxRecord.shot(7, 8)]);
      expect(read(file).centreline.stations.map((s) => s.name), [
        'x',
        'a.b.y',
        'a.[9]',
        'a.ș.1',
      ]);
    });

    test('skips chunks it does not know, wherever they stand', () {
      final file = LoxFile()
        ..chunk(6, [LoxRecord.raw(List.filled(16, 3))])
        ..chunk(77, [
          LoxRecord.raw([1, 2, 3]),
        ], count: 900)
        ..smallCave()
        ..chunk(5, []);
      expect(read(file).centreline.legs, hasLength(1));
    });

    test('reads the flags of legs, and a wall shot without its flag', () {
      final file = LoxFile()
        ..chunk(2, [
          LoxRecord.station(0, 'a'),
          LoxRecord.station(1, 'b', x: 1),
          LoxRecord.station(2, '-', x: 2),
        ])
        ..chunk(3, [
          LoxRecord.shot(0, 1, flags: 1),
          LoxRecord.shot(0, 1, flags: 2),
          LoxRecord.shot(0, 1, flags: 16),
          LoxRecord.shot(0, 2),
        ]);
      final legs = read(file).centreline.legs;
      expect(legs.map((l) => l.isSurface), [true, false, false, false]);
      expect(legs.map((l) => l.isDuplicate), [false, true, false, false]);
      expect(legs.map((l) => l.isSplay), [false, false, true, true]);
    });

    test('joins the wall pieces, winds them one way, drops flat ones', () {
      const square = <double>[0, 0, 0, 1, 0, 0, 1, 1, 0, 0, 1, 0];
      final file = LoxFile()
        ..smallCave()
        ..chunk(4, [
          LoxRecord.scrap(square, [0, 1, 2, 2, 2, 3, 0, 3, 2]),
          // The second triangle runs along the shared edge the same way.
          LoxRecord.scrap(square, [0, 1, 2, 0, 2, 1]),
          LoxRecord.scrap(square, [0, 1, 2, 2, 0, 3].reversed.toList()),
        ]);
      final walls = read(file).walls;
      expect(walls.vertexCount, 12);
      expect(walls.triangles.sublist(0, 6), [0, 1, 2, 2, 3, 0]);
      for (var t = 0; t < walls.triangles.length; t += 3) {
        expect(walls.triangles[t], lessThan(12));
      }
      expect(walls.triangleCount, 6);
    });

    test('refuses what cannot be the whole cave', () {
      final broken = <String, LoxFile>{
        'a leg to a station that is not there': LoxFile()
          ..smallCave()
          ..chunk(3, [LoxRecord.shot(0, 5)]),
        'two stations under one number': LoxFile()
          ..smallCave()
          ..chunk(2, [LoxRecord.station(1, 'again')]),
        'fewer records counted than there are': LoxFile()
          ..smallCave()
          ..chunk(3, [LoxRecord.shot(0, 1), LoxRecord.shot(1, 0)], count: 1),
        'more records counted than there are': LoxFile()
          ..smallCave()
          ..chunk(3, [LoxRecord.shot(0, 1)], count: 0xffffffff),
        'a wall corner that is not there': LoxFile()
          ..smallCave()
          ..chunk(4, [
            LoxRecord.scrap([0, 0, 0, 1, 0, 0, 1, 1, 0], [0, 1, 3]),
          ]),
        'more wall than the file has bytes': LoxFile()
          ..smallCave()
          ..chunk(4, [
            LoxRecord.raw([0, 0, 0x7fffffff, 0, 0xfffffff0, 0, 0, 0]),
          ]),
        'two wall pieces out of the same bytes': LoxFile()
          ..smallCave()
          ..chunk(4, [
            LoxRecord.scrap([0, 0, 0, 1, 0, 0, 1, 1, 0], [0, 1, 2]),
            LoxRecord.raw([0, 0, 3, 0, 72, 1, 72, 12]),
          ]),
        'a coordinate that is no number': LoxFile()
          ..smallCave()
          ..chunk(2, [LoxRecord.station(5, 'n', z: double.nan)]),
        'a coordinate off the Earth': LoxFile()
          ..smallCave()
          ..chunk(2, [LoxRecord.station(5, 'n', z: 1e300)]),
      };
      for (final MapEntry(key: what, value: file) in broken.entries) {
        expect(
          () => read(file),
          failsAs(SurveyGeometryFailure.damaged),
          reason: what,
        );
      }
    });

    test('says that a file without legs is empty', () {
      final file = LoxFile()..chunk(2, [LoxRecord.station(0, 'a')]);
      expect(() => read(file), failsAs(SurveyGeometryFailure.empty));
      expect(
        () => readSurveyGeometry(Uint8List(0), SurveyModelFormat.lox),
        failsAs(SurveyGeometryFailure.empty),
      );
    });

    test('names that repeat a long survey name do not fill the memory', () {
      final file = LoxFile()
        ..chunk(1, [
          LoxRecord.survey(0, '', parent: 0),
          LoxRecord.survey(1, 'n' * 1000000, parent: 0),
        ])
        ..chunk(2, [
          for (var i = 0; i < 2000; i++) LoxRecord.station(i, '$i', survey: 1),
        ])
        ..chunk(3, [LoxRecord.shot(0, 1)]);
      expect(() => read(file), failsAs(SurveyGeometryFailure.damaged));
    });
  });

  group('.3d', () {
    Uint8List file(List<int> items, {String version = 'v8', int flags = 0}) =>
        Uint8List.fromList([
          ...'Survex 3D Image File\n$version\nInvented\u0000\n@0\n'.codeUnits,
          flags,
          ...items,
        ]);
    List<int> point(int x, int y, int z) =>
        Uint8List.sublistView(Int32List.fromList([x, y, z]));
    SurveyGeometry read(Uint8List bytes) =>
        readSurveyGeometry(bytes, SurveyModelFormat.survex3d);
    final leg = [0x0f, ...point(0, 0, 0), 0x60, ...point(100, 0, 0)];

    test('names keep one character per byte, as the viewers read them', () {
      final name = utf8.encode('ș1');
      final cave = read(
        file([...leg, 0x82, name.length, ...name, ...point(0, 0, 0), 0, 0]),
      );
      expect(cave.centreline.stations.single.name, String.fromCharCodes(name));
    });

    test('a long name change takes the wide counts', () {
      final name = List.filled(300, 0x61);
      final cave = read(
        file([
          ...leg,
          ...[0x82, 0, 0, 0xff, 0x2c, 1, 0, 0, ...name, ...point(0, 0, 0)],
          ...[0x82, 0, 0xff, 0x2a, 1, 0, 0, 1, 0x62, ...point(0, 0, 0)],
          ...[0, 0],
        ]),
      );
      expect(cave.centreline.stations.last.name, 'aab');
    });

    test('other versions and unrolled caves are not supported', () {
      for (final version in ['v3', 'v7', 'v9', 'Bv0.01', 'v0.01']) {
        expect(
          () => read(file([...leg, 0, 0], version: version)),
          failsAs(SurveyGeometryFailure.unsupported),
          reason: version,
        );
      }
      expect(
        () => read(file([...leg, 0, 0], flags: 0x80)),
        failsAs(SurveyGeometryFailure.unsupported),
      );
    });

    test('refuses what cannot be the whole cave', () {
      final broken = <String, Uint8List>{
        'another file': Uint8List.fromList('not a survey\n'.codeUnits),
        'no version': file([...leg, 0, 0], version: 'x'),
        'no end mark': file(leg),
        'an end mark in the middle': file([...leg, 0, 0, ...leg, 0, 0]),
        'an unknown item': file([...leg, 0x20, 0, 0]),
        'a leg from nowhere': file([0x60, ...point(1, 1, 1), 0, 0]),
        'a name cut below nothing': file([
          ...leg,
          ...[0x82, 0x10, ...point(0, 0, 0), 0, 0],
        ]),
        'a name longer than the file': file([
          ...leg,
          ...[0x82, 0, 0, 0xff, 0xff, 0xff, 0xff, 0xff, 0x61],
        ]),
      };
      for (final MapEntry(key: what, value: bytes) in broken.entries) {
        expect(
          () => read(bytes),
          failsAs(SurveyGeometryFailure.damaged),
          reason: what,
        );
      }
      expect(() => read(file([0, 0])), failsAs(SurveyGeometryFailure.empty));
    });
  });
}
