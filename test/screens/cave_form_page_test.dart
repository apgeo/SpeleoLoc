import 'dart:async';

import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/add_new_cave.dart';
import 'package:speleoloc/screens/settings/settings_helper.dart';
import 'package:speleoloc/services/cave_repository.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/inline_load_retry.dart';

import '../support/change_log_rows.dart';
import '../support/layout_harness.dart';
import '../support/pump_app.dart';
import '../support/toast_host.dart';

/// The add and edit cave form over an in-memory database: what is stored and
/// logged, what stops a save, what a failed save keeps, and the surface area
/// choice. All names are invented.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late _ScriptedCaves caves;
  Uuid? popped;
  var returned = false;

  setUp(() {
    popped = null;
    returned = false;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        caveRepositoryProvider.overrideWith(
          (ref) => caves = _ScriptedCaves(
            ref.watch(appDatabaseProvider),
            ref.watch(currentUserServiceProvider),
            ref.watch(changeLoggerProvider),
          ),
        ),
      ],
    );
    initRootContainer(container);
    container.read(caveRepositoryProvider);
  });

  tearDown(() async {
    await LocServ.inst.setLocale('en');
    container.dispose();
    await db.close();
  });

  String t(String key) => LocServ.inst.t(key);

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

  Future<void> open(WidgetTester tester, {Cave? cave}) async {
    await pumpScreenWithToasts(
      tester,
      container,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              popped = await Navigator.push<Uuid>(
                context,
                MaterialPageRoute<Uuid>(
                  builder: (_) => CaveFormPage(cave: cave),
                ),
              );
              returned = true;
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tapAndWait(tester, find.text('open'));
  }

  Finder field(String labelKey) =>
      find.widgetWithText(TextFormField, t(labelKey));

  Finder saveButton(String labelKey) =>
      find.widgetWithText(ElevatedButton, t(labelKey));

  Future<List<Cave>> stored(WidgetTester tester) =>
      real(tester, () => caves.getCaves());

  Future<List<CavePlace>> places(WidgetTester tester) =>
      real(tester, () => db.select(db.cavePlaces).get());

  Future<Cave> seedCave(
    WidgetTester tester, {
    String title = 'Invented cave',
    Uuid? surfaceAreaUuid,
    String? description,
    String? index,
  }) async {
    final uuid = await real(
      tester,
      () => caves.addCave(
        title,
        surfaceAreaUuid: surfaceAreaUuid,
        description: description,
        caveLocalIndex: index,
      ),
    );
    return (await stored(tester)).singleWhere((c) => c.uuid == uuid);
  }

  Future<Uuid> seedSurfaceArea(WidgetTester tester, String title) =>
      real(tester, () => caves.addSurfaceArea(title: title));

  Future<void> chooseArea(WidgetTester tester, String title) async {
    await tester.tap(find.byType(DropdownButtonFormField<Uuid?>));
    await tester.pumpAndSettle();
    await tester.tap(find.text(title).last);
    await tester.pumpAndSettle();
  }

  group('adding a cave', () {
    testWidgets('stores the trimmed texts, the area and a main entrance, and '
        'answers with the new cave', (tester) async {
      final area = await seedSurfaceArea(tester, 'Karst A');
      await open(tester);
      await tester.enterText(field('cave_title'), '  Invented cave ');
      await tester.enterText(field('description'), ' Two levels ');
      await tester.enterText(field('cave_local_index'), ' 17 ');
      await chooseArea(tester, 'Karst A');
      await tapAndWait(tester, saveButton('add'));

      final cave = (await stored(tester)).single;
      expect(cave.title, 'Invented cave');
      expect(cave.description, 'Two levels');
      expect(cave.caveLocalIndex, '17');
      expect(cave.surfaceAreaUuid, area);
      expect(popped, cave.uuid);
      final entrance = (await places(tester)).single;
      expect(entrance.caveUuid, cave.uuid);
      expect(entrance.isEntrance, 1);
      expect(entrance.isMainEntrance, 1);
      for (final (table, uuid) in [
        ('caves', cave.uuid),
        ('cave_places', entrance.uuid),
      ]) {
        final changes = await real(tester, () => loggedChanges(db, table));
        expect(changes.single.entity, uuid);
        expect(changes.single.type, ChangeType.insert);
      }
    });

    testWidgets('empty description and index are stored as none, and no '
        'entrance is made when that setting is off', (tester) async {
      await real(
        tester,
        () => SettingsHelper.saveStringConfig(autoAddEntrancePlaceKey, 'false'),
      );
      await open(tester);
      await tester.enterText(field('cave_title'), 'Invented cave');
      await tester.enterText(field('description'), '   ');
      await tapAndWait(tester, saveButton('add'));

      final cave = (await stored(tester)).single;
      expect(cave.description, isNull);
      expect(cave.caveLocalIndex, isNull);
      expect(cave.surfaceAreaUuid, isNull);
      expect(await places(tester), isEmpty);
    });

    testWidgets('a blank title stores nothing and says what is missing', (
      tester,
    ) async {
      await open(tester);
      await tester.enterText(field('cave_title'), '   ');
      await tapAndWait(tester, saveButton('add'));

      expect(find.text(t('title_required')), findsOneWidget);
      expect(find.byType(CaveFormPage), findsOneWidget);
      expect(await stored(tester), isEmpty);
    });

    testWidgets('the button is off while saving, so a second tap adds no '
        'second cave', (tester) async {
      await open(tester);
      caves.gate = Completer<void>();
      await tester.enterText(field('cave_title'), 'Invented cave');
      await tester.tap(saveButton('add'));
      await tester.pump();

      expect(
        tester.widget<ElevatedButton>(saveButton('saving')).onPressed,
        isNull,
      );
      await tester.tap(saveButton('saving'), warnIfMissed: false);
      await tester.pump();
      caves.gate!.complete();
      await wait(tester);

      expect(await stored(tester), hasLength(1));
      expect(await places(tester), hasLength(1));
    });

    testWidgets('speaks Romanian', (tester) async {
      await tester.runAsync(() => LocServ.inst.setLocale('ro'));
      await open(tester);
      await tapAndWait(tester, find.widgetWithText(ElevatedButton, 'Adaugă'));
      expect(find.text('Titlul este obligatoriu'), findsOneWidget);
    });
  });

  group('editing a cave', () {
    testWidgets('shows what is stored and saving changes it, with the old '
        'values in the log', (tester) async {
      final a = await seedSurfaceArea(tester, 'Karst A');
      final b = await seedSurfaceArea(tester, 'Karst B');
      final cave = await seedCave(
        tester,
        surfaceAreaUuid: a,
        description: 'Old notes',
        index: '4',
      );
      await open(tester, cave: cave);

      expect(find.text(t('edit_cave')), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'Invented cave'), findsOne);
      expect(find.widgetWithText(TextFormField, 'Old notes'), findsOne);
      expect(find.widgetWithText(TextFormField, '4'), findsOne);
      expect(find.text('Karst A'), findsOneWidget);

      await tester.enterText(field('cave_title'), 'Renamed cave');
      await chooseArea(tester, 'Karst B');
      await tapAndWait(tester, saveButton('save'));

      expect(popped, cave.uuid);
      final after = (await stored(tester)).single;
      expect(after.title, 'Renamed cave');
      expect(after.surfaceAreaUuid, b);
      expect(after.description, 'Old notes');
      expect(after.caveLocalIndex, '4');
      expect(await places(tester), isEmpty, reason: 'editing adds no entrance');
      final update = (await real(
        tester,
        () => loggedChanges(db, 'caves'),
      )).where((c) => c.type == ChangeType.update).single;
      expect(update.entity, cave.uuid);
      expect(update.oldValues['title'], 'Invented cave');
      expect(update.oldValues.keys, contains('surface_area_uuid'));
      expect(update.oldValues.keys, isNot(contains('description')));
    });

    testWidgets('clearing the description and choosing no area removes both', (
      tester,
    ) async {
      final a = await seedSurfaceArea(tester, 'Karst A');
      final cave = await seedCave(
        tester,
        surfaceAreaUuid: a,
        description: 'Old notes',
      );
      await open(tester, cave: cave);
      await tester.enterText(field('description'), '');
      await chooseArea(tester, t('none'));
      await tapAndWait(tester, saveButton('save'));

      final after = (await stored(tester)).single;
      expect(after.description, isNull);
      expect(after.surfaceAreaUuid, isNull);
    });

    testWidgets('a title another cave of the area has is refused: the page '
        'and the typed text stay', (tester) async {
      final a = await seedSurfaceArea(tester, 'Karst A');
      await seedCave(tester, title: 'Taken', surfaceAreaUuid: a);
      final cave = await seedCave(tester, surfaceAreaUuid: a);
      await open(tester, cave: cave);
      await tester.enterText(field('cave_title'), 'Taken');
      await tapAndWait(tester, saveButton('save'));

      expect(find.text(t('cave_save_failed')), findsOneWidget);
      expect(returned, isFalse);
      expect(find.widgetWithText(TextFormField, 'Taken'), findsOneWidget);
      expect(
        tester.widget<ElevatedButton>(saveButton('save')).onPressed,
        isNotNull,
      );
      expect(
        (await stored(tester)).map((c) => c.title),
        unorderedEquals(['Taken', 'Invented cave']),
      );
      await drainToasts(tester);
    });

    testWidgets('surface areas that cannot be read offer a retry, and saving '
        'meanwhile keeps the cave in its area', (tester) async {
      final a = await seedSurfaceArea(tester, 'Karst A');
      final cave = await seedCave(tester, surfaceAreaUuid: a);
      caves.failAreas = true;
      await open(tester, cave: cave);
      expect(find.byType(InlineLoadRetry), findsOneWidget);

      await tester.enterText(field('cave_title'), 'Renamed cave');
      await tapAndWait(tester, saveButton('save'));

      final after = (await stored(tester)).single;
      expect(after.title, 'Renamed cave');
      expect(after.surfaceAreaUuid, a);
    });
  });
}

/// A [CaveRepository] whose writes can be held back and whose surface area
/// list can be made unreadable.
class _ScriptedCaves extends CaveRepository {
  _ScriptedCaves(super.db, super.user, super.logger);

  Completer<void>? gate;
  bool failAreas = false;

  @override
  Future<Uuid> addCave(
    String title, {
    Uuid? surfaceAreaUuid,
    String? description,
    String? caveLocalIndex,
  }) async {
    await gate?.future;
    return super.addCave(
      title,
      surfaceAreaUuid: surfaceAreaUuid,
      description: description,
      caveLocalIndex: caveLocalIndex,
    );
  }

  @override
  Future<List<SurfaceArea>> getSurfaceAreas() async {
    if (failAreas) throw Exception('database is locked');
    return super.getSurfaceAreas();
  }
}
