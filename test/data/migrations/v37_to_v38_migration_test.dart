import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/data/source/database/migrations/migrations.dart';

/// Functional coverage for [V37ToV38Migration]: the local-only table of
/// placement corrections it adds, with the reference that removes them, and
/// a second run changing nothing. Values are invented.
void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.customSelect('SELECT 1').get();
  });
  tearDown(() => db.close());

  Future<void> migrate() =>
      const V37ToV38Migration().apply(db, db.createMigrator());

  Future<List<Object?>> pragma(String sql, String column) async => [
    for (final row in await db.customSelect(sql).get()) row.data[column],
  ];

  test('adds the table, tied to the mapping it corrects', () async {
    await db.customStatement('DROP TABLE cave_model_placement');

    await migrate();

    expect(await db.select(db.caveModelPlacement).get(), isEmpty);
    const keys = 'PRAGMA foreign_key_list(cave_model_placement)';
    expect(await pragma(keys, 'table'), [
      'cave_place_model_stations',
      'cave_place_model_stations',
    ]);
    expect(await pragma(keys, 'on_delete'), ['CASCADE', 'CASCADE']);
    expect(await pragma(keys, 'on_update'), ['CASCADE', 'CASCADE']);
  });

  test(
    'has no column for a position, nor one the sync merge goes by',
    () async {
      expect(
        await pragma('PRAGMA table_info(cave_model_placement)', 'name'),
        unorderedEquals([
          'documentation_file_uuid',
          'cave_place_uuid',
          'turn_degrees',
          'shift_east',
          'shift_north',
          'shift_up',
          'entrance_check',
          'updated_at',
        ]),
      );
    },
  );

  test('a second run keeps the rows', () async {
    // Its mapping is not made here.
    await db.customStatement('PRAGMA foreign_keys = OFF');
    await db
        .into(db.caveModelPlacement)
        .insert(
          CaveModelPlacementCompanion.insert(
            documentationFileUuid: Uuid.v7(),
            cavePlaceUuid: Uuid.v7(),
            turnDegrees: 2,
            shiftEast: 1,
            shiftNorth: -1,
            shiftUp: 0.5,
            entranceCheck: 7,
            updatedAt: 1,
          ),
        );
    await migrate();
    expect(await db.select(db.caveModelPlacement).get(), hasLength(1));
  });
}
