import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/providers/terrain_view_providers.dart';

/// Every cave here is invented.
void main() {
  test('are those of all caves but one, named as on the surface map', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    Future<Uuid> cave(String title) async {
      final uuid = Uuid.v7();
      await db
          .into(db.caves)
          .insert(CavesCompanion.insert(uuid: uuid, title: title));
      return uuid;
    }

    Future<void> place(
      Uuid cave,
      String title, {
      double? latitude = 45,
      int entrance = 1,
    }) => db
        .into(db.cavePlaces)
        .insert(
          CavePlacesCompanion.insert(
            uuid: Uuid.v7(),
            caveUuid: cave,
            title: title,
            latitude: Value(latitude),
            longitude: const Value(25),
            isEntrance: Value(entrance),
          ),
        );

    final mine = await cave('Mine');
    await place(mine, 'Mine entrance');
    final single = await cave('Single');
    await place(single, 'Way in');
    await place(single, 'Hall', entrance: 0);
    final several = await cave('Several');
    await place(several, 'Upper');
    await place(several, 'Lower');
    await place(several, 'Lost', latitude: null);

    final others = container.read(otherEntrancesProvider);
    final labels = [
      for (final entrance in await others.beside(mine)) entrance.label,
    ];
    expect(labels, hasLength(3));
    expect(labels, contains('Single'));
    expect(labels.where((l) => l.contains('Upper')), hasLength(1));
    expect(labels.where((l) => l.contains('Lower')), hasLength(1));
    expect(await others.beside(null), hasLength(4));
  });
}
