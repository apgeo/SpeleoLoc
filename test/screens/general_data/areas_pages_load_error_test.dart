import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/general_data/cave_areas_page.dart';
import 'package:speleoloc/screens/general_data/surface_areas_page.dart';
import 'package:speleoloc/services/cave_repository.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/load_error_view.dart';

import '../../support/layout_harness.dart';
import '../../support/pump_app.dart';

/// The two area lists say so when their read fails, instead of showing an
/// empty list, and keep "add" off until a read has succeeded.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late _FlakyCaves caves;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        caveRepositoryProvider.overrideWith(
          (ref) => caves = _FlakyCaves(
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

  bool addEnabled(WidgetTester tester) =>
      tester
          .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.add))
          .onPressed !=
      null;

  Future<void> failsThenRecovers(
    WidgetTester tester,
    Widget page,
    String areaTitle,
  ) async {
    caves.failing = true;
    await pumpScreen(tester, container, page);

    expect(find.byType(LoadErrorView), findsOneWidget);
    expect(find.text(t('load_failed_message')), findsOneWidget);
    expect(find.text(areaTitle), findsNothing);
    expect(addEnabled(tester), isFalse);

    caves.failing = false;
    await tester.tap(find.text(t('retry')));
    await settleWithRealTime(tester);

    expect(find.byType(LoadErrorView), findsNothing);
    expect(find.text(areaTitle), findsOneWidget);
    expect(addEnabled(tester), isTrue);
  }

  testWidgets('cave areas: error view, retry, content', (tester) async {
    late Uuid cave;
    await tester.runAsync(() async {
      cave = await container
          .read(caveRepositoryProvider)
          .addCave('Invented cave');
      await container
          .read(caveRepositoryProvider)
          .addCaveArea(cave, 'Invented gallery');
    });
    await failsThenRecovers(
      tester,
      CaveAreasPage(caveUuid: cave),
      'Invented gallery',
    );
  });

  testWidgets('surface areas: error view, retry, content', (tester) async {
    await tester.runAsync(
      () => container
          .read(caveRepositoryProvider)
          .addSurfaceArea(title: 'Invented plateau'),
    );
    await failsThenRecovers(
      tester,
      const SurfaceAreasPage(),
      'Invented plateau',
    );
  });
}

class _FlakyCaves extends CaveRepository {
  _FlakyCaves(super.db, super.user, super.logger);

  bool failing = false;

  @override
  Future<List<CaveArea>> getCaveAreas(Uuid caveUuid) async {
    if (failing) throw StateError('invented failure');
    return super.getCaveAreas(caveUuid);
  }

  @override
  Future<List<SurfaceArea>> getSurfaceAreas() async {
    if (failing) throw StateError('invented failure');
    return super.getSurfaceAreas();
  }
}
