import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/services/terrain/areas/terrain_area_store.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

import '../../../support/invented_terrain_area.dart';

/// Heights an installation corrects after its ground was copied.
void main() {
  const cell = GroundTileId(9, 426, 384);
  final ground = inventedServerGround(heightOffsetM: 3);

  late Directory folder;
  late TerrainAreaStore store;
  var changes = 0;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('told_offsets_');
    changes = 0;
    store = TerrainAreaStore(() async => folder)
      ..changes.listen((_) => changes++);
    writeInventedServerArea(folder, cell, ground);
    writeInventedArea(folder, cell);
  });
  tearDown(() {
    store.dispose();
    folder.deleteSync(recursive: true);
  });

  Future<Map<bool, double>> offsets() async => {
    for (final area in await store.list())
      area.key.isFromService: area.info!.heightOffsetM,
  };

  Future<int> tell(Map<String, double> told) async {
    changes = 0;
    await store.tellHeightOffsets(told);
    await pumpEventQueue();
    return changes;
  }

  test('hold for that ground alone, and are told of once', () async {
    expect(await offsets(), {true: 0, false: 3});
    expect(await tell({ground.sourceId: 3}), 0, reason: 'nothing new');
    expect(await tell({ground.sourceId: 41.5, 'sxother': 7}), 1);
    expect(await offsets(), {true: 0, false: 41.5});
    expect(await tell({ground.sourceId: 41.5, 'sxother': 7}), 0);
    // Another installation answers, this one does not.
    expect(await tell({'sxthird': 1}), 0);
    expect(await offsets(), {true: 0, false: 41.5});
    // Ground of other ids does not pile up.
    expect(
      File(p.join(folder.path, 'height_offsets.json')).readAsStringSync(),
      isNot(contains('sxother')),
    );
    expect(await tell({ground.sourceId: 3}), 1);
    expect(await offsets(), {true: 0, false: 3});
  });

  test('that cannot be read leave the areas as they came', () async {
    for (final text in ['', '[]', '{"${ground.sourceId}": "x"}']) {
      File(p.join(folder.path, 'height_offsets.json')).writeAsStringSync(text);
      expect(await offsets(), {true: 0, false: 3}, reason: text);
    }
  });
}
