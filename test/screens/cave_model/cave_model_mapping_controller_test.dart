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
}
