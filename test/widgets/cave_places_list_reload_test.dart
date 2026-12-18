import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_places_list_page.dart';
import 'package:speleoloc/services/cave_place_repository.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/widgets/product_tour.dart';

import '../support/device_profiles.dart';
import '../support/layout_harness.dart';

/// Counts the list's reloads, and how many of them run at the same time.
class _CountingPlaces extends CavePlaceRepository {
  _CountingPlaces(super.db, super.currentUser, super.logger);

  int loads = 0;
  int _running = 0;
  int maxRunning = 0;

  @override
  Future<List<CavePlace>> getCavePlaces(Uuid caveUuid) async {
    loads++;
    _running++;
    if (_running > maxRunning) maxRunning = _running;
    try {
      // Long enough that the writes of a burst land while it runs.
      await Future<void>.delayed(const Duration(milliseconds: 10));
      return await super.getCavePlaces(caveUuid);
    } finally {
      _running--;
    }
  }
}

/// A burst of writes to a cave's places, as a sync or a batch of edits
/// makes, reloads the list a bounded number of times, never two reloads at
/// once, and the list ends on the last write.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late _CountingPlaces places;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        cavePlaceRepositoryProvider.overrideWith(
          (ref) => places = _CountingPlaces(
            ref.watch(appDatabaseProvider),
            ref.watch(currentUserServiceProvider),
            ref.watch(changeLoggerProvider),
          ),
        ),
      ],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('a burst of writes reloads the list a bounded number of times '
      'and shows the last one', (tester) async {
    late Uuid caveUuid;
    late Uuid placeUuid;
    await tester.runAsync(() async {
      await setAutoToursDisabled(true);
      caveUuid = await container.read(caveRepositoryProvider).addCave('Cave');
      final repo = container.read(cavePlaceRepositoryProvider);
      await repo.addCavePlace(caveUuid, 'Invented Place');
      placeUuid = (await repo.getCavePlaces(caveUuid)).single.uuid;
    });
    final error = await LayoutHarness.renderAndCatch(
      tester,
      deviceProfiles[1],
      () => UncontrolledProviderScope(
        container: container,
        child: CavePlacesListPage(caveUuid: caveUuid),
      ),
    );
    expect(error, isNull);
    await settle(tester);
    expect(find.text('Invented Place'), findsOneWidget);
    final before = places.loads;

    const writes = 20;
    // Each rename is its own transaction, so each one is a watch event. The
    // writes run in the test's own zone, interleaved with the reloads they
    // trigger, as they would in the app.
    var written = 0;
    unawaited(() async {
      for (var i = 1; i <= writes; i++) {
        await places.updateCavePlace(
          placeUuid,
          CavePlacesCompanion(title: Value('Renamed $i')),
        );
        written = i;
      }
    }());
    for (var i = 0; i < 200 && written < writes; i++) {
      await tester.pump(const Duration(milliseconds: 2));
    }
    expect(written, writes);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }

    expect(places.maxRunning, 1, reason: 'two reloads ran at once');
    expect(
      places.loads - before,
      lessThan(writes ~/ 2),
      reason: 'the burst was not folded into fewer reloads',
    );
    expect(find.text('Renamed $writes'), findsOneWidget);
    expect(find.text('Invented Place'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });
}
