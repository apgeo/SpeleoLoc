import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/repositories/cave_trip_store.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/service_locator.dart';

/// The trip history counts every trip's points in one grouped query rather
/// than loading each trip's points only to count them.
void main() {
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<Uuid> trip(Uuid cave, String title, Uuid author) =>
      CaveTripStore(db).insertCaveTrip(
        caveUuid: cave,
        title: title,
        startedAt: DateTime(2026, 10, 1, 9).millisecondsSinceEpoch,
        authorUuid: author,
      );

  Future<void> points(Uuid trip, Uuid place, int n, Uuid author) async {
    for (var i = 0; i < n; i++) {
      await CaveTripStore(db).insertTripPoint(
        tripUuid: trip,
        cavePlaceUuid: place,
        authorUuid: author,
        scannedAt: DateTime(2026, 10, 1, 10, i).millisecondsSinceEpoch,
      );
    }
  }

  test('counts each trip of the cave, and only that cave', () async {
    final author = await container
        .read(currentUserServiceProvider)
        .currentOrSystem();
    final caves = container.read(caveRepositoryProvider);
    final here = await caves.addCave('Here');
    final elsewhere = await caves.addCave('Elsewhere');
    final placeRepo = container.read(cavePlaceRepositoryProvider);
    await placeRepo.addCavePlace(here, 'Entrance');
    await placeRepo.addCavePlace(elsewhere, 'Sump');
    final hereSpot = (await placeRepo.findCavePlaceByTitle(here, 'Entrance'))!;
    final awaySpot = (await placeRepo.findCavePlaceByTitle(elsewhere, 'Sump'))!;

    final three = await trip(here, 'Three', author);
    final one = await trip(here, 'One', author);
    final none = await trip(here, 'None', author);
    final away = await trip(elsewhere, 'Away', author);
    await points(three, hereSpot.uuid, 3, author);
    await points(one, hereSpot.uuid, 1, author);
    await points(away, awaySpot.uuid, 2, author);

    final counts = await container
        .read(caveTripRepositoryProvider)
        .getTripPointCountsForCave(here);

    expect(counts, {three: 3, one: 1});
    expect(counts.containsKey(none), isFalse);
    expect(counts.containsKey(away), isFalse);
  });
}
