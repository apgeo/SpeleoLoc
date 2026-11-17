import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/utils/clock.dart';

import '../support/sync_device.dart';

/// A phone whose clock ran years ahead stamps its edits with that date, and
/// last-writer-wins would let them beat every honest edit until then. The
/// import takes such a stamp as at most a day ahead of its own clock, and
/// says so.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;

  setUp(() async => tmp = await Directory.systemTemp.createTemp('skew_'));
  tearDown(() => tmp.delete(recursive: true));

  Future<int> stampOn(SyncTestDevice d, Uuid place) async =>
      (await (d.db.select(
        d.db.cavePlaces,
      )..where((p) => p.uuid.equalsValue(place))).getSingle()).updatedAt!;

  test('an edit stamped far ahead of this phone\'s clock is brought back to '
      'a day ahead, and reported', () async {
    final wrong = FakeClock(DateTime.now().add(const Duration(days: 5 * 365)));
    final a = await SyncTestDevice.create(clock: wrong);
    final b = await SyncTestDevice.create();
    addTearDown(a.dispose);
    addTearDown(b.dispose);
    final cave = await a.caves.addCave('Invented Cave');
    await a.places.addCavePlace(cave, 'Junction');
    final place = await a.placeUuid(cave, 'Junction');

    final before = DateTime.now().add(const Duration(days: 1));
    final report = await a.sendTo(b, tmp, 'a1.zip');
    final after = DateTime.now().add(const Duration(days: 1));

    final stamp = await stampOn(b, place);
    expect(
      stamp,
      inInclusiveRange(
        before.millisecondsSinceEpoch,
        after.millisecondsSinceEpoch,
      ),
      reason: 'stamped ${DateTime.fromMillisecondsSinceEpoch(stamp)}',
    );
    expect(
      report.warnings.where(
        (w) => w.contains('cave_places') && w.contains('$place'),
      ),
      hasLength(1),
    );
  });

  test('an edit stamped within a day ahead keeps its stamp', () async {
    final close = FakeClock(DateTime.now().add(const Duration(hours: 2)));
    final a = await SyncTestDevice.create(clock: close);
    final b = await SyncTestDevice.create();
    addTearDown(a.dispose);
    addTearDown(b.dispose);
    final cave = await a.caves.addCave('Invented Cave');
    await a.places.addCavePlace(cave, 'Junction');
    final place = await a.placeUuid(cave, 'Junction');

    final report = await a.sendTo(b, tmp, 'a1.zip');

    expect(await stampOn(b, place), await stampOn(a, place));
    expect(report.warnings.where((w) => w.contains('$place')), isEmpty);
  });
}
