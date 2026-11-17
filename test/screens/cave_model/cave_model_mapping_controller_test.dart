import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/cave_model/cave_model_mapping_controller.dart';
import 'package:speleoloc/services/repository_interfaces.dart';

class _Places extends Fake implements ICavePlaceRepository {
  final changes = StreamController<List<CavePlace>>();

  @override
  Stream<List<CavePlace>> watchCavePlaces(Uuid caveUuid) => changes.stream;
}

class _Caves extends Fake implements ICaveRepository {
  final reply = Completer<List<CaveArea>>();

  @override
  Future<List<CaveArea>> getCaveAreas(Uuid caveUuid) => reply.future;
}

class _Mappings extends Fake implements IPlaceStationMappingRepository {
  final changes = StreamController<List<CavePlaceModelStation>>();

  @override
  Stream<List<CavePlaceModelStation>> watchMappingsForModel(Uuid model) =>
      changes.stream;
}

void main() {
  test('a screen closed while the areas load subscribes to nothing', () async {
    final places = _Places();
    final caves = _Caves();
    final mappings = _Mappings();
    final controller = CaveModelMappingController(
      caveUuid: Uuid.v7(),
      modelUuid: Uuid.v7(),
      places: places,
      caves: caves,
      mappings: mappings,
    );

    final started = controller.start();
    controller.dispose();
    caves.reply.complete(const <CaveArea>[]);
    await started;

    // A watch left open would outlive the controller and notify a disposed
    // listener on the next change.
    expect(places.changes.hasListener, isFalse);
    expect(mappings.changes.hasListener, isFalse);
  });

  group('the entrance depths are measured from', () {
    final cave = Uuid.v7();
    final model = Uuid.v7();

    CavePlace place(String title, {bool entrance = false, bool main = false}) =>
        CavePlace(
          uuid: Uuid.v7(),
          title: title,
          caveUuid: cave,
          isEntrance: entrance ? 1 : 0,
          isMainEntrance: main ? 1 : 0,
          updatedAt: 0,
        );

    CavePlaceModelStation mapped(CavePlace p) => CavePlaceModelStation(
      uuid: Uuid.v7(),
      cavePlaceUuid: p.uuid,
      caveUuid: cave,
      documentationFileUuid: model,
      station: 'm.${p.title}',
      needsReview: 0,
    );

    Future<CaveModelMappingController> started(
      List<CavePlace> places, {
      Set<Uuid> unresolved = const {},
    }) async {
      final placeRepo = _Places();
      final caves = _Caves()..reply.complete(const <CaveArea>[]);
      final mappingRepo = _Mappings();
      final controller = CaveModelMappingController(
        caveUuid: cave,
        modelUuid: model,
        places: placeRepo,
        caves: caves,
        mappings: mappingRepo,
      );
      addTearDown(controller.dispose);
      await controller.start();
      placeRepo.changes.add(places);
      mappingRepo.changes.add([for (final p in places) mapped(p)]);
      await pumpEventQueue();
      controller.markUnresolved(unresolved.map((u) => u.toString()));
      return controller;
    }

    test('the main entrance, not the first one in title order', () async {
      final side = place('A side entrance', entrance: true);
      final main = place('Z main entrance', entrance: true, main: true);
      final controller = await started([side, main]);

      expect(controller.referenceEntrance?.uuid, main.uuid);
    });

    test('an entrance the loaded model lacks is passed over', () async {
      final main = place('Main', entrance: true, main: true);
      final side = place('Side', entrance: true);
      final controller = await started([main, side], unresolved: {main.uuid});

      expect(controller.referenceEntrance?.uuid, side.uuid);
    });

    test('none when no entrance is mapped', () async {
      final controller = await started([place('Chamber')]);

      expect(controller.referenceEntrance, isNull);
    });
  });
}
