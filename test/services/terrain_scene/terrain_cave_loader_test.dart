import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/cave_geometry_providers.dart';
import 'package:speleoloc/providers/model_viewer_providers.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/providers/terrain_view_providers.dart';
import 'package:speleoloc/services/cave_geometry/cave_placement.dart';
import 'package:speleoloc/services/cave_geometry/placement_correction.dart';
import 'package:speleoloc/services/cave_geometry/survey_foot.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile.dart';
import 'package:speleoloc/services/terrain_scene/terrain_cave_loader.dart';

import '../../support/terrain_view_fixture.dart';

/// Which file of a cave is drawn into the ground, and by what it stands.
/// Every cave and place is invented.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late TerrainViewFixture phone;

  setUp(() async {
    phone = TerrainViewFixture();
    await phone.addCave();
  });
  tearDown(() => phone.dispose());

  Future<TerrainCaveSubject> load({DocumentationFile? model}) => phone.container
      .read(terrainCaveLoaderProvider)
      .load(phone.cave, model: model);

  Future<void> makeDefault(DocumentationFile model) => phone.container
      .read(caveDefaultModelRepositoryProvider)
      .setDefaultModel(phone.cave, model.uuid);

  test('a surveyed place needs no entrance at all', () async {
    final model = await phone.addModel('test_cave.lox');
    await phone.placeBySurvey(model);
    final subject = await load();
    expect(subject.problem, isNull);
    expect(subject.surveyed!.basis, CavePlacementBasis.surveyed);
    expect(subject.surveyed!.altitudeM, 800);
    expect(subject.placements, isNull);
    expect(subject.foot, isNull);
    expect(subject.fit, isNull);
  });

  test('a surveyed place goes before a correction, which is kept', () async {
    final model = await phone.addModel('test_cave.lox');
    await phone.addEntrance();
    final repository = phone.container.read(
      entrancePlacementRepositoryProvider,
    );
    final before = await load();
    const correction = PlacementCorrection(turnDegrees: 12, shiftEast: 5);
    await repository.save(before.placements!.chosen!, correction);

    await phone.placeBySurvey(model);
    final subject = await load();
    expect(subject.surveyed!.turnDegrees, 0);
    expect(subject.surveyed!.longitude, TerrainViewFixture.longitude);
    final kept = await repository.find(
      caveUuid: phone.cave,
      modelUuid: model.uuid,
      line: subject.geometry!.centreline,
      fileSha256: subject.geometry!.sha256Hex,
    );
    expect(kept.chosen!.correction, correction);
  });

  test('numbers of another file are not used', () async {
    final model = await phone.addModel('test_cave.lox');
    await phone.addEntrance();
    await phone.placeBySurvey(model, sha256Hex: 'ab' * 32);
    final subject = await load();
    expect(subject.problem, isNull);
    expect(subject.surveyed, isNull);
    expect(subject.placements!.chosen, isNotNull);
  });

  test('two servers that place one file differently are not told apart in '
      'silence', () async {
    final model = await phone.addModel('test_cave.lox');
    await phone.container
        .read(silexgisProfileRepositoryProvider)
        .save(
          const SilexgisProfile(
            profileUuid: 'invented-1',
            displayName: 'First',
            baseUrl: 'https://one.example',
          ),
        );
    await phone.placeBySurvey(model, profile: 'invented-1');
    await phone.placeBySurvey(model, profile: 'invented-2');
    expect((await load()).dispute, isNull);

    await phone.placeBySurvey(
      model,
      profile: 'invented-3',
      latitude: TerrainViewFixture.latitude + 0.001,
    );
    final subject = await load();
    expect(subject.surveyed!.latitude, TerrainViewFixture.latitude);
    expect(subject.dispute!.server, 'First');
    expect(subject.dispute!.distanceM, closeTo(111.1, 0.2));
  });

  group('without a height', () {
    test('it stands on the ground at its entrance', () async {
      final model = await phone.addModel('test_cave.lox');
      await phone.addEntrance();
      await phone.placeBySurvey(model, altitudeM: null);
      final subject = await load();
      expect(subject.problem, isNull);
      expect(subject.surveyed!.altitudeM, isNull);
      expect(subject.foot!.reason, SurveyFootReason.mappedEntrance);
      expect(subject.foot!.name, 'Upper entrance');
    });

    test('that entrance needs no coordinates', () async {
      final model = await phone.addModel('test_cave.lox');
      await phone.addEntrance(latitude: null, longitude: null);
      await phone.placeBySurvey(model, altitudeM: null);
      final subject = await load();
      expect(subject.problem, isNull);
      expect(subject.foot!.name, 'Upper entrance');
      expect(
        subject.foot!.point,
        subject.geometry!.centreline.stationNamed('test_cave.main.1')!.position,
      );
    });

    test('and is not needed at all', () async {
      final model = await phone.addModel('test_cave.lox');
      await phone.placeBySurvey(model, altitudeM: null);
      for (final add in [
        () async {},
        () => phone.addEntrance(station: null),
        () => phone.addEntrance(
          title: 'Lower entrance',
          station: 'of.another.version',
        ),
      ]) {
        await add();
        final subject = await load();
        expect(subject.problem, isNull);
        expect(subject.surveyed, isNotNull);
        expect(
          subject.foot!.reason,
          isNot(SurveyFootReason.mappedEntrance),
          reason: 'the survey has to do',
        );
      }
    });
  });

  group('of a .lox and a .3d of one survey', () {
    late DocumentationFile lox;
    late DocumentationFile survex;

    setUp(() async {
      lox = await phone.addModel('test_cave.lox');
      final entrance = await phone.addEntrance();
      survex = await phone.addModel('test_cave.3d');
      await phone.map(entrance, 'test_cave.main.1');
      await makeDefault(survex);
    });

    test('the .lox is drawn', () async {
      final subject = await load();
      expect(subject.model!.uuid, lox.uuid);
      expect(subject.isOneOfSeveral, isTrue);
    });

    test('the one with a place is, whichever it is', () async {
      await makeDefault(lox);
      await phone.placeBySurvey(survex);
      // Nothing says so before the file is opened but its recorded hash.
      expect((await load()).model!.uuid, lox.uuid);
      final placed = await phone.container
          .read(silexgisSurveyModelsProvider)
          .readAll('invented-profile');
      await (phone.db.update(
        phone.db.documentationFiles,
      )..where((t) => t.uuid.equalsValue(survex.uuid))).write(
        DocumentationFilesCompanion(
          fileHash: Value(placed.values.single.sha256),
        ),
      );
      final subject = await load();
      expect(subject.model!.uuid, survex.uuid);
      expect(subject.surveyed, isNotNull);
    });

    test('the .3d asked for stays, and borrows no numbers', () async {
      await phone.placeBySurvey(lox);
      expect((await load()).model!.uuid, lox.uuid);
      final asked = await load(model: survex);
      expect(asked.model!.uuid, survex.uuid);
      expect(asked.surveyed, isNull);
      expect(asked.placements!.chosen, isNotNull);
    });

    test('a .lox that cannot be placed leaves the .3d', () async {
      await (phone.db.delete(
        phone.db.cavePlaceModelStations,
      )..where((t) => t.documentationFileUuid.equalsValue(lox.uuid))).go();
      expect((await load()).model!.uuid, survex.uuid);
    });
  });

  test('a .lox of another survey does not take the place of the chosen '
      'model', () async {
    final other = await phone.addModel('test_surface.lox');
    await phone.placeBySurvey(other);
    final chosen = await phone.addModel('test_cave.3d');
    await phone.addEntrance();
    await makeDefault(chosen);
    final subject = await load();
    expect(subject.model!.uuid, chosen.uuid);
    expect(subject.surveyed, isNull);
  });
}
