import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/cave_model/cave_model_mapping_controller.dart';
import 'package:speleoloc/services/repository_interfaces.dart';

class _Places extends Fake implements ICavePlaceRepository {
  int watches = 0;

  @override
  Stream<List<CavePlace>> watchCavePlaces(Uuid caveUuid) {
    watches++;
    return const Stream.empty();
  }
}

class _Caves extends Fake implements ICaveRepository {
  final areas = Completer<List<CaveArea>>();

  @override
  Future<List<CaveArea>> getCaveAreas(Uuid caveUuid) => areas.future;
}

class _Mappings extends Fake implements IPlaceStationMappingRepository {
  int watches = 0;

  @override
  Stream<List<CavePlaceModelStation>> watchMappingsForModel(Uuid modelUuid) {
    watches++;
    return const Stream.empty();
  }
}

void main() {
  test(
    'a controller disposed while it starts leaves no watch behind',
    () async {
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
      caves.areas.complete(const []);
      await started;

      expect(places.watches, 0);
      expect(mappings.watches, 0);
    },
  );
}
