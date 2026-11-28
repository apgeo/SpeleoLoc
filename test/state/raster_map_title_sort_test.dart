import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/state/raster_map_sort_options.dart';

void main() {
  final cave = Uuid.v7();

  RasterMap map(String title, int order) => RasterMap(
    uuid: Uuid.v7(),
    title: title,
    mapType: 'plan',
    fileName: '$order.png',
    orderIndex: order,
    caveUuid: cave,
  );

  List<String> titles(RasterMapSortOption option, List<RasterMap> maps) =>
      option.apply(maps, const []).map((m) => m.title).toList();

  final maps = [
    map('Zănoaga', 0),
    map('șura', 1),
    map('Alpha', 2),
    map('Țara', 3),
    map('beta', 4),
  ];

  test('map titles sort in Romanian alphabet order, ignoring case', () {
    const option = RasterMapSortOption(
      field: RasterMapSortField.title,
      ascending: true,
    );
    expect(titles(option, maps), ['Alpha', 'beta', 'șura', 'Țara', 'Zănoaga']);
  });

  test('descending reverses the Romanian order', () {
    const option = RasterMapSortOption(
      field: RasterMapSortField.title,
      ascending: false,
    );
    expect(titles(option, maps), ['Zănoaga', 'Țara', 'șura', 'beta', 'Alpha']);
  });
}
