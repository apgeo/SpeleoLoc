import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/silexgis/model/sync_review.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_row_repository.dart';
import 'package:speleoloc/utils/clock.dart';

/// What is held is held per installation and per section, and a decision
/// that arrives after the caver settled an earlier one is put to them again.
void main() {
  final clock = FakeClock(DateTime.utc(2026, 11, 3, 8));

  late AppDatabase db;
  late SilexgisHeldRowRepository heldRows;
  final place = Uuid.v7();

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    heldRows = SilexgisHeldRowRepository(db, clock: clock);
  });
  tearDown(() => db.close());

  Future<void> hold(
    String profile, {
    SyncUploadSection section = SyncUploadSection.rows,
    String reviewId = 'review-1',
  }) => heldRows.recordHeld(profile, <SilexgisHeldEntry>[
    SilexgisHeldEntry(
      section: section,
      entityUuid: place,
      entityTable: 'cave_places',
      reviewId: reviewId,
    ),
  ]);

  Future<SilexgisHeldItem> heldOn(
    String profile, [
    SyncUploadSection section = SyncUploadSection.rows,
  ]) async => (await heldRows.readSection(profile, section))[place]!;

  test(
    'a decision on one installation leaves another\'s review alone',
    () async {
      // Two installations number their reviews each on its own, so the same
      // review identifier can name a proposal on both.
      await hold('p-a');
      await hold('p-b');

      await heldRows.recordDecision(
        'p-a',
        reviewId: 'review-1',
        outcome: SyncReviewOutcome.rejected,
      );

      expect((await heldOn('p-a')).outcome, SyncReviewOutcome.rejected);
      final other = await heldOn('p-b');
      expect(other.outcome, isNull);
      expect(other.isWaiting, isTrue);
    },
  );

  test('clearing a row in one section leaves it held in another', () async {
    await hold('p-a');
    await hold(
      'p-a',
      section: SyncUploadSection.placeStations,
      reviewId: 'review-2',
    );

    await heldRows.clear('p-a', SyncUploadSection.rows, <Uuid>[place]);

    expect(await heldRows.readSection('p-a', SyncUploadSection.rows), isEmpty);
    expect(
      (await heldOn('p-a', SyncUploadSection.placeStations)).reviewId,
      'review-2',
    );
  });

  test('a decision after the caver kept their version is put to them '
      'again', () async {
    await hold('p-a');
    await heldRows.recordDecision(
      'p-a',
      reviewId: 'review-1',
      outcome: SyncReviewOutcome.rejected,
    );
    await heldRows.markKept('p-a', SyncUploadSection.rows, place);
    expect((await heldOn('p-a')).awaitsCaver, isFalse);

    // A reviewer may accept what they turned down, under the same review.
    await heldRows.recordDecision(
      'p-a',
      reviewId: 'review-1',
      outcome: SyncReviewOutcome.accepted,
    );

    final held = await heldOn('p-a');
    expect(held.keptAt, isNull);
    expect(held.awaitsCaver, isTrue);
    expect((await heldRows.counts('p-a')).toDecide, 1);
  });

  test('a kept row that goes from here is still known as removed there, and '
      'one that waited is forgotten', () async {
    final other = Uuid.v7();
    await hold('p-a', section: SyncUploadSection.placeStations);
    await heldRows.recordDeletedOnServer(
      'p-a',
      place,
      entityTable: 'cave_places',
      localUpdatedAt: 5,
    );
    await heldRows.markKept('p-a', SyncUploadSection.rows, place);
    await heldRows.recordConflicts('p-a', <SilexgisConflictEntry>[
      SilexgisConflictEntry(
        section: SyncUploadSection.rows,
        entityUuid: other,
        entityTable: 'cave_places',
        code: 'sync.conflict',
      ),
    ]);

    await heldRows.clearGoneHere('p-a', SyncUploadSection.rows, <Uuid>[
      place,
      other,
    ]);
    // Said twice, it is still known.
    await heldRows.clearGoneHere('p-a', SyncUploadSection.rows, <Uuid>[place]);

    final rows = await heldRows.readSection('p-a', SyncUploadSection.rows);
    expect(rows.keys, <Uuid>[place]);
    expect(rows[place]!.isRemovedThere, isTrue);
    expect(rows[place]!.isDeletedOnServer, isFalse);
    expect(rows[place]!.awaitsCaver, isFalse);
    expect(
      (await heldOn('p-a', SyncUploadSection.placeStations)).isWaiting,
      isTrue,
    );
    // Gone from here as well, it says nothing until it is back.
    expect((await heldRows.counts('p-a')).keptAfterRemoval, 0);
    expect((await heldRows.counts('p-a', returned: 1)).keptAfterRemoval, 1);
  });

  test('only a later stamp than the one a row went with is a change', () async {
    Future<SilexgisHeldItem> wentWith(int? stamp) async {
      await heldRows.recordRemovedThere(
        'p-a',
        SyncUploadSection.rows,
        place,
        entityTable: 'cave_places',
        localUpdatedAt: stamp,
      );
      return heldOn('p-a');
    }

    final known = await wentWith(100);
    expect(known.changedSinceRemoval(100), isFalse);
    expect(known.changedSinceRemoval(90), isFalse);
    expect(known.changedSinceRemoval(101), isTrue);
    expect((await wentWith(null)).changedSinceRemoval(1), isTrue);
  });
}
