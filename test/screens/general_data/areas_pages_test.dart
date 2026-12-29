import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/general_data/cave_areas_page.dart';
import 'package:speleoloc/screens/general_data/surface_areas_page.dart';
import 'package:speleoloc/services/cave_repository.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';

import '../../support/change_log_rows.dart';
import '../../support/layout_harness.dart';
import '../../support/pump_app.dart';
import '../../support/toast_host.dart';

/// The cave areas and surface areas pages over an in-memory database:
/// deleting an area asks first and leaves what was in it, what is deleted is
/// logged, a delete that cannot be made says why, and the caller is told
/// whether anything changed. All names are invented.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late _FailingCaves caves;
  bool? popped;

  setUp(() {
    popped = null;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        caveRepositoryProvider.overrideWith(
          (ref) => caves = _FailingCaves(
            ref.watch(appDatabaseProvider),
            ref.watch(currentUserServiceProvider),
            ref.watch(changeLoggerProvider),
          ),
        ),
      ],
    );
    initRootContainer(container);
    // Built outside the test's fake clock, which its database work must not
    // be tied to.
    container.read(caveRepositoryProvider);
  });

  tearDown(() async {
    await LocServ.inst.setLocale('en');
    container.dispose();
    await db.close();
  });

  String t(String key, [Map<String, String>? args]) =>
      LocServ.inst.t(key, args);

  Future<T> real<T>(WidgetTester tester, Future<T> Function() body) async =>
      (await tester.runAsync(body)) as T;

  Future<void> wait(WidgetTester tester) async {
    await settleWithRealTime(tester);
    await tester.pumpAndSettle();
  }

  Future<void> tapAndWait(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await wait(tester);
  }

  /// Opens [page] from a button, so that what it pops can be read.
  Future<void> open(WidgetTester tester, Widget page) async {
    await pumpScreenWithToasts(
      tester,
      container,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => popped = await Navigator.push<bool>(
              context,
              MaterialPageRoute<bool>(builder: (_) => page),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tapAndWait(tester, find.text('open'));
  }

  Finder rowButton(String title, IconData icon) => find.descendant(
    of: find.widgetWithText(ListTile, title),
    matching: find.byIcon(icon),
  );

  group('CaveAreasPage', () {
    late Uuid cave;

    Future<Uuid> addArea(WidgetTester tester, String title) async {
      await real(tester, () => caves.addCaveArea(cave, title));
      return (await real(
        tester,
        () => caves.getCaveAreas(cave),
      )).singleWhere((a) => a.title == title).uuid;
    }

    Future<void> seed(WidgetTester tester) async {
      cave = await real(tester, () => caves.addCave('Invented cave'));
    }

    Future<List<String>> titles(WidgetTester tester) async => (await real(
      tester,
      () => caves.getCaveAreas(cave),
    )).map((a) => a.title).toList();

    Future<CavePlace> place(WidgetTester tester, Uuid uuid) => real(
      tester,
      () async =>
          (await container.read(cavePlaceRepositoryProvider).findById(uuid))!,
    );

    Future<Uuid> addPlace(WidgetTester tester, String title, Uuid? area) async {
      final uuid = Uuid.v7();
      await real(
        tester,
        () => container
            .read(cavePlaceRepositoryProvider)
            .addCavePlaceFromCompanion(
              CavePlacesCompanion.insert(
                uuid: uuid,
                title: title,
                caveUuid: cave,
                caveAreaUuid: Value(area),
              ),
            ),
      );
      return uuid;
    }

    testWidgets('a cave without areas shows an empty list and the add '
        'button works', (tester) async {
      await seed(tester);
      await open(tester, CaveAreasPage(caveUuid: cave));
      expect(find.byType(ListTile), findsNothing);

      await tapAndWait(tester, find.byIcon(Icons.add));
      await tester.enterText(find.byType(TextField), 'Invented hall');
      await tapAndWait(tester, find.text(t('save')));

      expect(find.widgetWithText(ListTile, 'Invented hall'), findsOneWidget);
      expect(find.text(t('area_saved')), findsOneWidget);
      expect(await titles(tester), ['Invented hall']);

      await tapAndWait(tester, find.byType(BackButton));
      expect(popped, isTrue, reason: 'the caller reloads its areas');
      await drainToasts(tester);
    });

    testWidgets('leaving without a change tells the caller so', (tester) async {
      await seed(tester);
      await addArea(tester, 'Invented hall');
      await open(tester, CaveAreasPage(caveUuid: cave));
      await tapAndWait(tester, find.byType(BackButton));
      expect(popped, isFalse);
    });

    testWidgets('a long list reaches its last area', (tester) async {
      await seed(tester);
      for (var i = 1; i <= 60; i++) {
        await addArea(tester, 'Gallery $i');
      }
      await open(tester, CaveAreasPage(caveUuid: cave));
      expect(find.text('Gallery 60'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('Gallery 60'),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Gallery 60'), findsOneWidget);
    });

    testWidgets('declining the question keeps the area', (tester) async {
      await seed(tester);
      await addArea(tester, 'Invented hall');
      await open(tester, CaveAreasPage(caveUuid: cave));

      await tapAndWait(tester, rowButton('Invented hall', Icons.delete));
      expect(find.text(t('delete_area_confirm')), findsOneWidget);
      await tapAndWait(tester, find.text(t('cancel')));

      expect(await titles(tester), ['Invented hall']);
      await tapAndWait(tester, find.byType(BackButton));
      expect(popped, isFalse);
    });

    testWidgets('deleting an area removes that area only; its places stay in '
        'the cave and the delete is logged', (tester) async {
      await seed(tester);
      final hall = await addArea(tester, 'Hall');
      final sump = await addArea(tester, 'Sump');
      final inHall = await addPlace(tester, 'Invented bend', hall);
      final inSump = await addPlace(tester, 'Invented pool', sump);
      await open(tester, CaveAreasPage(caveUuid: cave));

      await tapAndWait(tester, rowButton('Hall', Icons.delete));
      await tapAndWait(tester, find.text(t('yes')));

      expect(await titles(tester), ['Sump']);
      expect(find.widgetWithText(ListTile, 'Hall'), findsNothing);
      expect(find.text(t('area_deleted')), findsOneWidget);
      expect((await place(tester, inHall)).caveAreaUuid, isNull);
      expect((await place(tester, inSump)).caveAreaUuid, sump);

      final deleted = (await real(
        tester,
        () => loggedChanges(db, 'cave_areas'),
      )).where((c) => c.type == ChangeType.delete).single;
      expect(deleted.entity, hall);
      expect(deleted.oldValues['title'], 'Hall');
      await tapAndWait(tester, find.byType(BackButton));
      expect(popped, isTrue);
      await drainToasts(tester);
    });

    testWidgets('an area that cannot go because a place title would be taken '
        'twice says which title, and stays', (tester) async {
      await seed(tester);
      final hall = await addArea(tester, 'Hall');
      await addPlace(tester, 'Station 1', null);
      final inHall = await addPlace(tester, 'Station 1', hall);
      await open(tester, CaveAreasPage(caveUuid: cave));

      await tapAndWait(tester, rowButton('Hall', Icons.delete));
      await tapAndWait(tester, find.text(t('yes')));

      expect(
        find.text(t('delete_area_place_title_taken', {'title': 'Station 1'})),
        findsOneWidget,
      );
      expect(await titles(tester), ['Hall']);
      expect((await place(tester, inHall)).caveAreaUuid, hall);
      await drainToasts(tester);
    });

    testWidgets('a delete that fails says so and keeps the row', (
      tester,
    ) async {
      await seed(tester);
      await addArea(tester, 'Hall');
      await open(tester, CaveAreasPage(caveUuid: cave));
      caves.failDeletes = true;

      await tapAndWait(tester, rowButton('Hall', Icons.delete));
      await tapAndWait(tester, find.text(t('yes')));

      expect(find.text(t('delete_area_failed')), findsOneWidget);
      expect(find.text(t('area_deleted')), findsNothing);
      expect(find.widgetWithText(ListTile, 'Hall'), findsOneWidget);
      expect(await titles(tester), ['Hall']);
      await drainToasts(tester);
    });

    testWidgets('renaming from the row shows the new name and logs the old '
        'one', (tester) async {
      await seed(tester);
      final hall = await addArea(tester, 'Hall');
      await open(tester, CaveAreasPage(caveUuid: cave));

      await tapAndWait(tester, rowButton('Hall', Icons.edit));
      await tester.enterText(find.byType(TextField), 'Great hall');
      await tapAndWait(tester, find.text(t('save')));

      expect(find.widgetWithText(ListTile, 'Great hall'), findsOneWidget);
      final update = (await real(
        tester,
        () => loggedChanges(db, 'cave_areas'),
      )).where((c) => c.type == ChangeType.update).single;
      expect(update.entity, hall);
      expect(update.oldValues['title'], 'Hall');
      await drainToasts(tester);
    });

    testWidgets('speaks Romanian', (tester) async {
      await tester.runAsync(() => LocServ.inst.setLocale('ro'));
      await seed(tester);
      await addArea(tester, 'Sala');
      await open(tester, CaveAreasPage(caveUuid: cave));
      expect(find.text('Zonele peșterii'), findsOneWidget);
      await tapAndWait(tester, rowButton('Sala', Icons.delete));
      expect(
        find.text('Aceasta va șterge aria. Sigur doriți să continuați?'),
        findsOneWidget,
      );
    });
  });

  group('SurfaceAreasPage', () {
    Future<Uuid> addSurfaceArea(
      WidgetTester tester,
      String title, {
      String? description,
    }) {
      return real(
        tester,
        () => caves.addSurfaceArea(title: title, description: description),
      );
    }

    Future<List<String>> titles(WidgetTester tester) async => (await real(
      tester,
      () => caves.getSurfaceAreas(),
    )).map((a) => a.title).toList();

    testWidgets('lists titles with their descriptions', (tester) async {
      await addSurfaceArea(tester, 'Karst A', description: 'Invented ridge');
      await addSurfaceArea(tester, 'Karst B');
      await open(tester, const SurfaceAreasPage());

      expect(find.widgetWithText(ListTile, 'Invented ridge'), findsOneWidget);
      expect(
        tester
            .widget<ListTile>(find.widgetWithText(ListTile, 'Karst B'))
            .subtitle,
        isNull,
      );
    });

    testWidgets('declining the question keeps the area', (tester) async {
      await addSurfaceArea(tester, 'Karst A');
      await open(tester, const SurfaceAreasPage());

      await tapAndWait(tester, rowButton('Karst A', Icons.delete));
      expect(find.text(t('delete_area_confirm')), findsOneWidget);
      await tapAndWait(tester, find.text(t('cancel')));

      expect(await titles(tester), ['Karst A']);
      await tapAndWait(tester, find.byType(BackButton));
      expect(popped, isFalse);
    });

    testWidgets('deleting an area keeps its caves, outside any area, and '
        'logs it', (tester) async {
      final a = await addSurfaceArea(tester, 'Karst A');
      final b = await addSurfaceArea(tester, 'Karst B');
      final inA = await real(
        tester,
        () => caves.addCave('Invented cave', surfaceAreaUuid: a),
      );
      final inB = await real(
        tester,
        () => caves.addCave('Other cave', surfaceAreaUuid: b),
      );
      await open(tester, const SurfaceAreasPage());

      await tapAndWait(tester, rowButton('Karst A', Icons.delete));
      await tapAndWait(tester, find.text(t('yes')));

      expect(await titles(tester), ['Karst B']);
      expect(find.text(t('surface_area_deleted')), findsOneWidget);
      final after = await real(tester, () => caves.getCaves());
      expect(after.singleWhere((c) => c.uuid == inA).surfaceAreaUuid, isNull);
      expect(after.singleWhere((c) => c.uuid == inB).surfaceAreaUuid, b);
      final deleted = (await real(
        tester,
        () => loggedChanges(db, 'surface_areas'),
      )).where((c) => c.type == ChangeType.delete).single;
      expect(deleted.entity, a);
      expect(deleted.oldValues['title'], 'Karst A');
      await tapAndWait(tester, find.byType(BackButton));
      expect(popped, isTrue);
      await drainToasts(tester);
    });

    testWidgets('a delete that fails says so and keeps the row', (
      tester,
    ) async {
      await addSurfaceArea(tester, 'Karst A');
      await open(tester, const SurfaceAreasPage());
      caves.failDeletes = true;

      await tapAndWait(tester, rowButton('Karst A', Icons.delete));
      await tapAndWait(tester, find.text(t('yes')));

      expect(find.text(t('delete_area_failed')), findsOneWidget);
      expect(find.text(t('surface_area_deleted')), findsNothing);
      expect(find.widgetWithText(ListTile, 'Karst A'), findsOneWidget);
      expect(await titles(tester), ['Karst A']);
      await drainToasts(tester);
    });

    testWidgets('an area added here is listed and reported to the caller', (
      tester,
    ) async {
      await open(tester, const SurfaceAreasPage());
      expect(find.byType(ListTile), findsNothing);

      await tapAndWait(tester, find.byIcon(Icons.add));
      await tester.enterText(
        find.widgetWithText(TextField, t('enter_surface_area_title')),
        'Karst C',
      );
      await tapAndWait(tester, find.text(t('save')));

      expect(find.widgetWithText(ListTile, 'Karst C'), findsOneWidget);
      expect(find.text(t('surface_area_saved')), findsOneWidget);
      await tapAndWait(tester, find.byType(BackButton));
      expect(popped, isTrue);
      await drainToasts(tester);
    });

    testWidgets('the entrance QR range asks for the numbers and cancelling '
        'generates nothing', (tester) async {
      await addSurfaceArea(tester, 'Karst A');
      await open(tester, const SurfaceAreasPage());

      await tapAndWait(tester, rowButton('Karst A', Icons.qr_code_2));
      expect(find.text(t('generate_entrance_qr_range')), findsOneWidget);
      await tapAndWait(tester, find.text(t('cancel')));

      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(SurfaceAreasPage), findsOneWidget);
    });
  });
}

/// A [CaveRepository] whose area deletes can be made to fail, as a locked
/// database would.
class _FailingCaves extends CaveRepository {
  _FailingCaves(super.db, super.user, super.logger);

  bool failDeletes = false;

  @override
  Future<void> deleteCaveArea(CaveArea area) async {
    if (failDeletes) throw Exception('database is locked');
    return super.deleteCaveArea(area);
  }

  @override
  Future<void> deleteSurfaceArea(SurfaceArea area) async {
    if (failDeletes) throw Exception('database is locked');
    return super.deleteSurfaceArea(area);
  }
}
