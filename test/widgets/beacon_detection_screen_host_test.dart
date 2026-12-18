import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/location/last_located_place.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/widgets/beacon_detection_screen_host.dart';

class _NoMaps extends Fake implements IRasterMapRepository {
  @override
  Future<List<RasterMap>> getRasterMaps(Uuid caveUuid) async => const [];
}

class _NoPins extends Fake implements IDefinitionRepository {}

/// Detection handles its triggers one at a time, so opening a place must
/// hand control back once the page is pushed, not when the caver leaves it.
void main() {
  testWidgets('openPlace completes while the opened page is still shown', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: const Text('Invented home'),
        onGenerateRoute: (settings) => MaterialPageRoute<bool>(
          settings: settings,
          builder: (_) => const Text('Invented place page'),
        ),
      ),
    );
    final host = BeaconDetectionScreenHost(
      navigator: navigator,
      trips: () => throw UnimplementedError(),
      rasterMaps: _NoMaps.new,
      definitions: _NoPins.new,
      lastLocated: LastLocatedPlace(),
    );
    final place = CavePlace(
      uuid: Uuid.v7(),
      caveUuid: Uuid.v7(),
      title: 'Invented place',
      isEntrance: 0,
      isMainEntrance: 0,
    );

    var opened = false;
    unawaited(host.openPlace(place).then((_) => opened = true));
    await tester.pumpAndSettle();

    expect(opened, isTrue);
    expect(find.text('Invented place page'), findsOneWidget);
  });
}
