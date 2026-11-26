import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_trip/trip_rule_text.dart';
import 'package:speleoloc/screens/cave_trip_page.dart';
import 'package:speleoloc/services/cave_trip_service.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/services/trip_rule_exception.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

import '../support/device_profiles.dart';
import '../support/layout_harness.dart';

/// A refused trip action is explained in the user's language, not in the
/// English the trip service writes to the log.
void main() {
  useLayoutHarness();

  tearDown(() => LocServ.inst.setLocale('en'));

  group('every trip rule has a sentence', () {
    for (final locale in const ['en', 'ro']) {
      test('in $locale', () async {
        await LocServ.inst.setLocale(locale);
        for (final rule in TripRule.values) {
          final text = tripRuleText(rule);
          expect(text.trim(), isNotEmpty, reason: '$rule in $locale');
          expect(text, isNot(contains('_')), reason: '$rule names no key');
        }
      });
    }
  });

  group('on the trip page', () {
    late AppDatabase db;
    late ProviderContainer container;
    late CaveTripService service;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      container = ProviderContainer(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
      );
      initRootContainer(container);
      service = container.read(caveTripServiceProvider);
    });

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    testWidgets('a restart refused because another trip started meanwhile '
        'says so in Romanian', (tester) async {
      final ended = (await tester.runAsync(() async {
        await LocServ.inst.setLocale('ro');
        await setAutoToursDisabled(true);
        final cave = await container.read(caveRepositoryProvider).addCave('C');
        final uuid = await service.startTrip(cave, 'Old');
        await service.stopTrip();
        return uuid;
      }))!;

      LayoutHarness.applyProfile(tester, deviceProfiles[1]);
      await tester.pumpWidget(
        MaterialApp(
          home: UncontrolledProviderScope(
            container: container,
            child: CaveTripPage(tripUuid: ended),
          ),
          builder: (context, child) => Stack(
            children: [
              SizedBox.expand(child: child),
              const AppToastHost(),
            ],
          ),
        ),
      );
      await settle(tester);

      await tester.tap(find.text(LocServ.inst.t('trip_restart')));
      await settle(tester);
      // Another trip starts while the confirmation is open.
      await tester.runAsync(() async {
        final cave = await container.read(caveRepositoryProvider).addCave('D');
        await service.startTrip(cave, 'Now');
      });
      await tester.tap(find.byKey(const ValueKey('trip_restart_confirm')));
      await settle(tester);

      expect(
        find.text(
          'Altă tură se înregistrează. Oprește-o înainte să repornești '
          'tura aceasta.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('stop it before'), findsNothing);
      // Let the toast run out so no timer outlives the test.
      await tester.pump(const Duration(seconds: 6));
    });
  });
}
