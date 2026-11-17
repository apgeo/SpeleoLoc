import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_place_repository.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/user_repository.dart';

/// A place's title is unique within its area of a cave, or among the places
/// outside any area; the same title may stand in two areas. Values are
/// invented.
void main() {
  late AppDatabase db;
  late CavePlaceRepository places;
  final cave = Uuid.v7();
  final hall = Uuid.v7();
  final gallery = Uuid.v7();
  late Uuid outside;
  late Uuid inHall;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    late ChangeLogger logger;
    final currentUser = CurrentUserService(
      db,
      UserRepository(db, () => logger),
      ConfigurationRepository(db),
    );
    logger = ChangeLogger(db, currentUser);
    places = CavePlaceRepository(db, currentUser, logger);
    await db
        .into(db.caves)
        .insert(CavesCompanion.insert(uuid: cave, title: 'Invented Cave'));
    for (final (uuid, title) in [(hall, 'Hall'), (gallery, 'Gallery')]) {
      await db
          .into(db.caveAreas)
          .insert(
            CaveAreasCompanion.insert(uuid: uuid, title: title, caveUuid: cave),
          );
    }
    Future<Uuid> place(Uuid? area) => places.addCavePlaceFromCompanion(
      CavePlacesCompanion.insert(
        uuid: Uuid.v7(),
        title: 'Chamber',
        caveUuid: cave,
        caveAreaUuid: Value(area),
      ),
    );
    outside = await place(null);
    inHall = await place(hall);
  });

  tearDown(() => db.close());

  test('outside any area, the place outside any area holds it', () async {
    expect((await places.findTitleHolder(cave, 'Chamber'))?.uuid, outside);
  });

  test('in an area, only a place of that area holds it', () async {
    expect(
      (await places.findTitleHolder(cave, 'Chamber', caveAreaUuid: hall))?.uuid,
      inHall,
    );
    expect(
      await places.findTitleHolder(cave, 'Chamber', caveAreaUuid: gallery),
      isNull,
    );
  });

  test('a place does not hold its own title against itself', () async {
    expect(
      await places.findTitleHolder(
        cave,
        'Chamber',
        caveAreaUuid: hall,
        excludeUuid: inHall,
      ),
      isNull,
    );
  });
}
