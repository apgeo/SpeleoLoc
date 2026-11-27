import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/state/raster_map_reselection.dart';

/// After "Manage raster maps" a map screen must not keep the row it held:
/// that row may be deleted, or renamed, by then.
void main() {
  final cave = Uuid.v7();

  RasterMap map(Uuid uuid, String title, int order) => RasterMap(
    uuid: uuid,
    title: title,
    mapType: 'plan',
    fileName: '$title.png',
    orderIndex: order,
    caveUuid: cave,
  );

  test('the reloaded row for the same map wins over the held one', () {
    final uuid = Uuid.v7();
    final renamed = map(uuid, 'Renamed', 1);
    final maps = [map(Uuid.v7(), 'Other', 0), renamed];

    expect(reselectRasterMap(maps, uuid), same(renamed));
  });

  test('a deleted map falls back to the first one left', () {
    final first = map(Uuid.v7(), 'First', 0);
    final maps = [first, map(Uuid.v7(), 'Second', 1)];

    expect(reselectRasterMap(maps, Uuid.v7()), same(first));
  });

  test('nothing is selected when no map is left', () {
    expect(reselectRasterMap(const [], Uuid.v7()), isNull);
  });

  test('a screen that had no map yet takes the first', () {
    final first = map(Uuid.v7(), 'First', 0);

    expect(reselectRasterMap([first], null), same(first));
  });
}
