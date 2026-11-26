import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/cave_trip_service.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/services/trip_rule_exception.dart';

/// Each refusal of a trip action names the rule it enforces, so a screen can
/// say it in the user's language instead of showing the service's English.
void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late CaveTripService service;
  late Uuid caveUuid;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    initRootContainer(container);
    caveUuid = await container.read(caveRepositoryProvider).addCave('Cave');
    service = container.read(caveTripServiceProvider);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Matcher breaks(TripRule rule) =>
      throwsA(isA<TripRuleException>().having((e) => e.rule, 'rule', rule));

  test('starting while another trip records', () async {
    await service.startTrip(caveUuid, 'First');

    await expectLater(
      service.startTrip(caveUuid, 'Second'),
      breaks(TripRule.startWhileOtherRecording),
    );
  });

  test('restarting while another trip records', () async {
    final ended = await service.startTrip(caveUuid, 'Old');
    await service.stopTrip();
    await service.startTrip(caveUuid, 'Now');

    await expectLater(
      service.restartTrip(ended),
      breaks(TripRule.restartWhileOtherRecording),
    );
  });

  test('ending a trip that is still recording', () async {
    final live = await service.startTrip(caveUuid, 'Live');

    await expectLater(
      service.updateTripWindow(live, endedAt: DateTime(2030)),
      breaks(TripRule.endOnLiveTrip),
    );
  });

  test('moving the start past the end', () async {
    final trip = await service.startTrip(caveUuid, 'Old');
    await service.stopTrip();

    await expectLater(
      service.updateTripWindow(trip, startedAt: DateTime(2100)),
      breaks(TripRule.endBeforeStart),
    );
  });
}
