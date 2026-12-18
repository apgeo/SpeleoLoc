import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_places_list_page.dart';
import 'package:speleoloc/services/cave_place_repository.dart';
import 'package:speleoloc/services/cave_repository.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/load_error_view.dart';

import '../support/layout_harness.dart';
import '../support/pump_app.dart';

/// A cave whose places or own record cannot be read says so and offers a
/// retry, instead of listing no places.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late bool failPlaces;
  late bool failCave;
  late Uuid cave;

  setUp(() {
    failPlaces = false;
    failCave = false;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        cavePlaceRepositoryProvider.overrideWith(
          (ref) => _FlakyPlaces(
            () => failPlaces,
            ref.watch(appDatabaseProvider),
            ref.watch(currentUserServiceProvider),
            ref.watch(changeLoggerProvider),
          ),
        ),
        caveRepositoryProvider.overrideWith(
          (ref) => _FlakyCaves(
            () => failCave,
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

  String t(String key) => LocServ.inst.t(key);

  Future<void> seed(WidgetTester tester) async {
    await tester.runAsync(() async {
      cave = await container
          .read(caveRepositoryProvider)
          .addCave('Invented cave');
      await container
          .read(cavePlaceRepositoryProvider)
          .addCavePlace(cave, 'Invented hall');
    });
  }

  Future<void> retryRecovers(WidgetTester tester, void Function() fix) async {
    expect(find.byType(LoadErrorView), findsOneWidget);
    expect(find.text('Invented hall'), findsNothing);

    fix();
    await tester.tap(find.text(t('retry')));
    await settleWithRealTime(tester);

    expect(find.byType(LoadErrorView), findsNothing);
    expect(find.text('Invented hall'), findsOneWidget);

    // The page's watch on the places ends with a timer of drift's.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('the places cannot be read: error view, retry, list', (
    tester,
  ) async {
    await seed(tester);
    failPlaces = true;
    await pumpScreen(tester, container, CavePlacesListPage(caveUuid: cave));

    await retryRecovers(tester, () => failPlaces = false);
  });

  testWidgets('the cave cannot be read: error view, retry, list', (
    tester,
  ) async {
    await seed(tester);
    failCave = true;
    await pumpScreen(tester, container, CavePlacesListPage(caveUuid: cave));

    await retryRecovers(tester, () => failCave = false);
  });
}

class _FlakyPlaces extends CavePlaceRepository {
  _FlakyPlaces(this._failing, super.db, super.user, super.logger);

  final bool Function() _failing;

  @override
  Future<List<CavePlace>> getCavePlaces(Uuid caveUuid) async {
    if (_failing()) throw StateError('invented failure');
    return super.getCavePlaces(caveUuid);
  }
}

class _FlakyCaves extends CaveRepository {
  _FlakyCaves(this._failing, super.db, super.user, super.logger);

  final bool Function() _failing;

  @override
  Future<Cave?> findById(Uuid uuid) async {
    if (_failing()) throw StateError('invented failure');
    return super.findById(uuid);
  }
}
