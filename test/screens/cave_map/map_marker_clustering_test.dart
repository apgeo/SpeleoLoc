import 'dart:ui';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:speleoloc/screens/cave_map/map_marker_clustering.dart';

void main() {
  group('clusterByGrid', () {
    test('points in the same cell merge into one group', () {
      final groups = clusterByGrid([
        const ClusterPoint('a', Offset(10, 10)),
        const ClusterPoint('b', Offset(50, 50)),
        const ClusterPoint('c', Offset(300, 300)),
      ], cellSize: 64);

      expect(groups, hasLength(2));
      final merged = groups.firstWhere((g) => g.length == 2);
      expect({merged[0].item, merged[1].item}, {'a', 'b'});
      expect(groups.firstWhere((g) => g.length == 1).single.item, 'c');
    });

    test('cell boundaries split, including negative offsets', () {
      final groups = clusterByGrid([
        const ClusterPoint('left', Offset(-1, 10)), // cell (-1, 0)
        const ClusterPoint('right', Offset(1, 10)), // cell (0, 0)
      ], cellSize: 64);
      expect(groups, hasLength(2));
    });

    test('group order follows the first member of each group', () {
      final groups = clusterByGrid([
        const ClusterPoint(1, Offset(300, 300)),
        const ClusterPoint(2, Offset(10, 10)),
        const ClusterPoint(3, Offset(310, 310)),
      ], cellSize: 64);
      expect(groups.first.first.item, 1);
      expect(groups.first, hasLength(2));
      expect(groups.last.single.item, 2);
    });

    test('empty input yields no groups', () {
      expect(clusterByGrid<int>(const []), isEmpty);
    });
  });

  group('clusterGridOffset', () {
    // Invented points a few hundred metres apart around one valley.
    final points = [
      for (var i = 0; i < 40; i++)
        LatLng(45.5 + (i * 37 % 23) * 0.0004, 22.5 + (i * 53 % 29) * 0.0004),
    ];

    MapCamera camera(LatLng center, double zoom) => MapCamera(
      crs: const Epsg3857(),
      center: center,
      zoom: zoom,
      rotation: 0,
      nonRotatedSize: const Size(400, 800),
    );

    Set<Set<int>> groups(MapCamera camera) => {
      for (final group in clusterByGrid([
        for (var i = 0; i < points.length; i++)
          ClusterPoint(i, clusterGridOffset(camera, points[i])),
      ]))
        {for (final p in group) p.item},
    };

    test('panning the map does not regroup the places', () {
      final before = groups(camera(const LatLng(45.505, 22.505), 15.4));
      for (final shift in [0.0001, 0.00037, 0.0011, 0.0023]) {
        final panned = camera(LatLng(45.505 + shift, 22.505 - shift), 15.4);
        expect(groups(panned), before, reason: 'pan by $shift');
      }
    });

    test('groups by whole zoom levels', () {
      expect(
        groups(camera(const LatLng(45.505, 22.505), 15.1)),
        groups(camera(const LatLng(45.505, 22.505), 15.9)),
      );
    });
  });
}
