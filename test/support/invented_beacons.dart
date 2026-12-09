import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';

/// Proximity UUID of the invented iBeacons.
const inventedProximityUuid = 'E2C56DB5-DFFB-48D2-B060-D0F5A71096E0';

/// A place called [title] in [cave].
Future<Uuid> seedPlaceIn(
  ProviderContainer container,
  Uuid cave,
  String title,
) async {
  final places = container.read(cavePlaceRepositoryProvider);
  await places.addCavePlace(cave, title);
  return (await places.findCavePlaceByTitle(cave, title))!.uuid;
}

/// A cave called [caveTitle] with one place called [placeTitle], returned
/// as (cave, place).
Future<(Uuid, Uuid)> seedPlace(
  ProviderContainer container,
  String caveTitle,
  String placeTitle,
) async {
  final cave = await container.read(caveRepositoryProvider).addCave(caveTitle);
  return (cave, await seedPlaceIn(container, cave, placeTitle));
}

/// Registers an iBeacon at [place] and returns its registration.
Future<Uuid> seedIBeacon(
  ProviderContainer container, {
  required Uuid cave,
  required Uuid place,
  int major = 1,
  int minor = 1,
  String? model,
}) => container
    .read(beaconRepositoryProvider)
    .registerBeacon(
      cavePlaceUuid: place,
      caveUuid: cave,
      proximityUuid: inventedProximityUuid,
      major: major,
      minor: minor,
      model: model,
    );

/// Registers a Ruuvi tag at [place] and returns its registration.
Future<Uuid> seedRuuvi(
  ProviderContainer container, {
  required Uuid cave,
  required Uuid place,
  String mac = 'AA:BB:CC:00:00:01',
  String? model,
}) => container
    .read(beaconRepositoryProvider)
    .registerRuuviTag(
      cavePlaceUuid: place,
      caveUuid: cave,
      macAddress: mac,
      model: model,
    );

/// The registration [uuid] as the repository lists it.
Future<CavePlaceBeacon> registrationOf(
  ProviderContainer container,
  Uuid uuid,
) async {
  final all = await container.read(beaconRepositoryProvider).getAllBeacons();
  return all.firstWhere((b) => b.beacon.uuid == uuid).beacon;
}
