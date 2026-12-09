import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';

import '../support/populated_cave.dart';
import '../support/sync_assertions.dart';
import '../support/sync_device.dart';

/// Deleting a selection of places at once leaves the same rows, the same
/// tombstones and the same logged edits as deleting them one by one, and
/// watchers of the cave's places hear of it once.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late SyncTestDevice batch;
  late SyncTestDevice single;
  late PopulatedCave full;
  late Uuid kept;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('batch_delete_');
    batch = await SyncTestDevice.create();
    single = await SyncTestDevice.create();
    full = await PopulatedCave.build(batch);
    await batch.places.addCavePlace(full.cave, 'Invented Shaft');
    kept = await batch.placeUuid(full.cave, 'Invented Shaft');
    await batch.db.insertDocumentationLink(
      documentationFileUuid: full.recording,
      link: DocumentationGeofeatureLink(
        type: GeofeatureType.cavePlace,
        geofeatureUuid: full.pinnedPlace,
      ),
    );
    await batch.db.insertDocumentationLink(
      documentationFileUuid: full.recording,
      link: DocumentationGeofeatureLink(
        type: GeofeatureType.cavePlace,
        geofeatureUuid: kept,
      ),
    );
    // The second phone starts from the same records, uuid for uuid.
    await batch.sendTo(single, tmp, 'seed.zip');
    await expectConverged(batch.db, single.db);
    await tick();
  });

  tearDown(() async {
    await batch.dispose();
    await single.dispose();
    await tmp.delete(recursive: true);
  });

  Future<Set<Uuid>> logIds(SyncTestDevice d) async => {
    for (final r in await d.db.select(d.db.changeLog).get()) r.uuid,
  };

  // Each entry written since [before], as table, row, kind and the old
  // values it carries, sorted so the order of writing does not matter.
  Future<List<String>> logSince(SyncTestDevice d, Set<Uuid> before) async {
    final out = <String>[];
    for (final r in await d.db.select(d.db.changeLog).get()) {
      if (before.contains(r.uuid)) continue;
      final fields = await (d.db.select(
        d.db.changeLogField,
      )..where((f) => f.changeUuid.equalsValue(r.uuid))).get();
      final values = [
        for (final f in fields) '${f.fieldName}=${f.oldValueShort}',
      ]..sort();
      out.add('${r.entityTable} ${r.entityUuid} ${r.changeType} $values');
    }
    return out..sort();
  }

  test('a selection deleted at once matches the same places deleted one by '
      'one', () async {
    final selection = full.rows['cave_places']!.toList();
    final batchBefore = await logIds(batch);
    final singleBefore = await logIds(single);

    await batch.places.deleteCavePlaces(selection);
    for (final id in selection) {
      await single.places.deleteCavePlace(id);
    }

    await expectConverged(batch.db, single.db);
    await expectNoOrphans(batch.db);
    expect(await batch.uuidsOf('cave_places'), {kept});
    final batchLog = await logSince(batch, batchBefore);
    expect(batchLog, await logSince(single, singleBefore));
    // Every cascade the single delete performs is in there.
    for (final table in [
      'cave_places',
      'cave_place_to_raster_map_definitions',
      'cave_place_beacons',
      'cave_place_model_stations',
      'documentation_files_to_geofeatures',
      'cave_trip_points',
    ]) {
      expect(
        batchLog.where((e) => e.startsWith('$table ')),
        isNotEmpty,
        reason: '$table has no log entry',
      );
    }
  });

  test('watchers of the cave hear of a deleted selection once', () async {
    final emissions = <List<CavePlace>>[];
    final sub = batch.places
        .watchCavePlaces(full.cave)
        .skip(1)
        .listen(emissions.add);
    addTearDown(sub.cancel);
    // Let the watch settle on its first result before anything changes.
    await tick();

    await batch.places.deleteCavePlaces(full.rows['cave_places']!.toList());
    await tick();

    expect(emissions, hasLength(1));
    expect(emissions.single.map((p) => p.uuid), [kept]);
  });

  test('an empty selection writes nothing', () async {
    final before = await logIds(batch);
    await batch.places.deleteCavePlaces(const []);
    expect(await logIds(batch), before);
  });
}
