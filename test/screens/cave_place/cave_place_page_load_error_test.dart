import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_place_page.dart';
import 'package:speleoloc/services/cave_place_repository.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/load_error_view.dart';

import '../../support/layout_harness.dart';
import '../../support/pump_app.dart';

/// An existing place whose read throws shows the error view, not a form that
/// looks empty and could be saved over the stored place; Retry loads it.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late bool failing;
  late ProviderContainer container;

  setUp(() {
    failing = true;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        cavePlaceRepositoryProvider.overrideWith(
          (ref) => _FlakyPlaces(
            () => failing,
            ref.watch(appDatabaseProvider),
            ref.watch(currentUserServiceProvider),
            ref.watch(changeLoggerProvider),
          ),
        ),
      ],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  testWidgets('a failing read shows the error view and Retry shows the place', (
    tester,
  ) async {
    late Uuid caveUuid;
    late Uuid placeUuid;
    await tester.runAsync(() async {
      caveUuid = await container.read(caveRepositoryProvider).addCave('Cave');
      final places = container.read(cavePlaceRepositoryProvider);
      await places.addCavePlace(caveUuid, 'Invented chamber');
      placeUuid = (await places.findCavePlaceByTitle(
        caveUuid,
        'Invented chamber',
      ))!.uuid;
    });

    await pumpScreen(
      tester,
      container,
      CavePlacePage(caveUuid: caveUuid, cavePlaceUuid: placeUuid),
    );

    expect(find.byType(LoadErrorView), findsOneWidget);
    expect(find.text(LocServ.inst.t('load_failed_message')), findsOneWidget);
    expect(find.byType(TextFormField), findsNothing);
    expect(_appBarButton(Icons.save).onPressed, isNull);
    expect(_appBarButton(Icons.travel_explore).onPressed, isNull);

    failing = false;
    await tester.tap(find.text(LocServ.inst.t('retry')));
    await settleWithRealTime(tester);

    expect(find.byType(LoadErrorView), findsNothing);
    expect(find.text('Invented chamber'), findsWidgets);
    expect(_appBarButton(Icons.save).onPressed, isNotNull);
    expect(_appBarButton(Icons.travel_explore).onPressed, isNotNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });
}

IconButton _appBarButton(IconData icon) => find
    .descendant(of: find.byType(AppBar), matching: find.byIcon(icon))
    .evaluate()
    .single
    .findAncestorWidgetOfExactType<IconButton>()!;

class _FlakyPlaces extends CavePlaceRepository {
  _FlakyPlaces(this._failing, super.db, super.user, super.logger);

  final bool Function() _failing;

  @override
  Future<CavePlace?> findById(Uuid id) async {
    if (_failing()) throw StateError('invented failure');
    return super.findById(id);
  }
}
