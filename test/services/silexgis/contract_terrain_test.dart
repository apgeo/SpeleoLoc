import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/silexgis/model/sync_terrain.dart';
import 'package:speleoloc/services/silexgis/silexgis_contract.dart';

import 'contract_fixtures.dart';

/// Replays the recorded list of an installation's grounds.
void main() {
  final exchange = ContractExchange('33-terrain');

  test('is a plain read of the whole list', () {
    expect(exchange.requestLine, 'GET ${SilexgisContract.terrainPath}');
  });

  test('names two grounds, newest first, with what a copy needs', () {
    final [extended, plain] = SyncTerrainGround.listFrom(exchange.responseBody);
    expect(extended.id, '<extended-ground>');
    expect(extended.url, '/terrain/builds/<extended-ground-address>/');
    expect(extended.version, '1.1.0-bbbbbbbbbbbb');
    expect(extended.surveyHeightOffsetM, 41.5);
    expect(extended.isDrawn, isTrue);
    expect(extended.attribution, contains('Invented valley survey'));
    expect(extended.licence, contains('CC BY 4.0'));
    expect(plain.surveyHeightOffsetM, 0);
    expect(plain.isDrawn, isFalse);
  });

  test('credit and licence may be missing, the rest may not', () {
    const bare = {'id': 'g', 'url': '/t/', 'version': 'v'};
    final ground = SyncTerrainGround.listFrom({
      'grounds': [bare],
    }).single;
    expect(ground.attribution, isNull);
    expect(ground.licence, isNull);
    expect(ground.surveyHeightOffsetM, 0);
    expect(ground.isDrawn, isFalse);
    for (final missing in bare.keys) {
      expect(
        () => SyncTerrainGround.listFrom({
          'grounds': [
            {...bare}..remove(missing),
          ],
        }),
        throwsA(anything),
        reason: missing,
      );
    }
    expect(() => SyncTerrainGround.listFrom(const {}), throwsA(anything));
  });
}
