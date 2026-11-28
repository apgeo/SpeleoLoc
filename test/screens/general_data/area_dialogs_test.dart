import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/general_data/cave_area_dialog.dart';
import 'package:speleoloc/screens/general_data/surface_area_dialog.dart';
import 'package:speleoloc/services/cave_repository.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

import '../../support/layout_harness.dart';
import '../../support/pump_app.dart';
import '../../support/toast_host.dart';

/// The add/edit dialogs of caves' areas and surface areas, over an in-memory
/// database: an empty name never reaches the repository, a name already
/// taken keeps the dialog and what was typed, and cancel stores nothing.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late _GatedCaves caves;
  bool? result;

  setUp(() {
    result = null;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        caveRepositoryProvider.overrideWith(
          (ref) => caves = _GatedCaves(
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

  Future<T> real<T>(WidgetTester tester, Future<T> Function() body) async =>
      (await tester.runAsync(body))!;

  /// A page with one button that opens the dialog [builder] returns.
  Future<void> host(
    WidgetTester tester,
    Future<bool?> Function(BuildContext) open,
  ) async {
    await pumpScreenWithToasts(
      tester,
      container,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => result = await open(context),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> tapAndSettle(WidgetTester tester, Finder f) async {
    await tester.tap(f);
    await settleWithRealTime(tester);
    await tester.pumpAndSettle();
  }

  group('CaveAreaDialog', () {
    late Uuid cave;

    Future<void> seed(WidgetTester tester) async {
      cave = await real(
        tester,
        () => container.read(caveRepositoryProvider).addCave('Invented cave'),
      );
      await real(
        tester,
        () => container.read(caveRepositoryProvider).addCaveArea(cave, 'Hall'),
      );
    }

    Future<List<CaveArea>> stored(WidgetTester tester) => real(
      tester,
      () => container.read(caveRepositoryProvider).getCaveAreas(cave),
    );

    Future<void> openNew(WidgetTester tester) async {
      await seed(tester);
      await host(tester, (c) => CaveAreaDialog.show(c, caveUuid: cave));
    }

    testWidgets('a blank name is not stored and the dialog stays', (
      tester,
    ) async {
      await openNew(tester);
      await tester.enterText(find.byType(TextField), '   ');
      await tapAndSettle(tester, find.text(t('save')));

      expect(find.byType(AlertDialog), findsOneWidget);
      expect((await stored(tester)).map((a) => a.title), ['Hall']);
    });

    testWidgets('a name is stored trimmed and the dialog answers true', (
      tester,
    ) async {
      await openNew(tester);
      expect(find.text(t('add_cave_area')), findsOneWidget);
      await tester.enterText(find.byType(TextField), '  Gallery ');
      await tapAndSettle(tester, find.text(t('save')));

      expect(find.byType(AlertDialog), findsNothing);
      expect(result, isTrue);
      expect(
        (await stored(tester)).map((a) => a.title),
        unorderedEquals(['Gallery', 'Hall']),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a name the cave already has keeps the dialog, the typed '
        'text and an enabled Save', (tester) async {
      await openNew(tester);
      await tester.enterText(find.byType(TextField), 'Hall');
      await tapAndSettle(tester, find.text(t('save')));

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text(t('area_save_failed')), findsOneWidget);
      expect(result, isNull);
      expect(find.widgetWithText(TextField, 'Hall'), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, t('save')))
            .onPressed,
        isNotNull,
      );
      expect((await stored(tester)).map((a) => a.title), ['Hall']);

      // Changing the name afterwards goes through.
      await tester.enterText(find.byType(TextField), 'Hall 2');
      await tapAndSettle(tester, find.text(t('save')));
      expect(result, isTrue);
      expect(await stored(tester), hasLength(2));
      await drainToasts(tester);
    });

    testWidgets('the same name in another cave is fine', (tester) async {
      await seed(tester);
      final other = await real(
        tester,
        () => container.read(caveRepositoryProvider).addCave('Other cave'),
      );
      await host(tester, (c) => CaveAreaDialog.show(c, caveUuid: other));
      await tester.enterText(find.byType(TextField), 'Hall');
      await tapAndSettle(tester, find.text(t('save')));
      expect(result, isTrue);
    });

    testWidgets('cancel answers false and stores nothing', (tester) async {
      await openNew(tester);
      await tester.enterText(find.byType(TextField), 'Gallery');
      await tapAndSettle(tester, find.text(t('cancel')));

      expect(find.byType(AlertDialog), findsNothing);
      expect(result, isFalse);
      expect((await stored(tester)).map((a) => a.title), ['Hall']);
    });

    testWidgets('editing shows the stored name and renames; saving it '
        'unchanged is not a duplicate of itself', (tester) async {
      await seed(tester);
      final hall = (await stored(tester)).single;
      await host(
        tester,
        (c) => CaveAreaDialog.show(c, caveUuid: cave, existing: hall),
      );
      expect(find.text(t('edit')), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Hall'), findsOneWidget);

      await tapAndSettle(tester, find.text(t('save')));
      expect(result, isTrue);
      expect((await stored(tester)).single.title, 'Hall');

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Great hall');
      await tapAndSettle(tester, find.text(t('save')));
      expect((await stored(tester)).single.title, 'Great hall');
    });

    testWidgets('a second tap on Save while storing does not store '
        'twice', (tester) async {
      await openNew(tester);
      caves.gate = Completer<void>();
      await tester.enterText(find.byType(TextField), 'Gallery');
      await tester.tap(find.text(t('save')));
      await tester.pump();

      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, t('save')))
            .onPressed,
        isNull,
        reason: 'Save is disabled while the write is under way',
      );
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, t('cancel')))
            .onPressed,
        isNull,
      );
      caves.gate!.complete();
      await settleWithRealTime(tester);
      await tester.pumpAndSettle();
      expect(
        (await stored(tester)).map((a) => a.title),
        unorderedEquals(['Gallery', 'Hall']),
      );
    });
  });

  group('SurfaceAreaDialog', () {
    Future<List<SurfaceArea>> stored(WidgetTester tester) => real(
      tester,
      () => container.read(caveRepositoryProvider).getSurfaceAreas(),
    );

    Future<void> openNew(WidgetTester tester) async {
      await real(
        tester,
        () => container
            .read(caveRepositoryProvider)
            .addSurfaceArea(title: 'Karst A'),
      );
      await host(tester, SurfaceAreaDialog.show);
    }

    Finder field(String labelKey) =>
        find.widgetWithText(TextField, t(labelKey));

    testWidgets('a blank title is not stored and the dialog stays', (
      tester,
    ) async {
      await openNew(tester);
      await tester.enterText(field('enter_surface_area_title'), ' ');
      await tester.enterText(field('description'), 'Only a description');
      await tapAndSettle(tester, find.text(t('save')));

      expect(find.byType(AlertDialog), findsOneWidget);
      expect((await stored(tester)).map((a) => a.title), ['Karst A']);
    });

    testWidgets('title and identifier are stored trimmed, an empty '
        'description as none', (tester) async {
      await openNew(tester);
      expect(find.text(t('add_surface_area')), findsOneWidget);
      expect(find.text(t('generate_codes')), findsNothing);
      await tester.enterText(field('enter_surface_area_title'), ' Karst B ');
      await tester.enterText(field('general_area_identifier'), ' KB ');
      await tester.enterText(field('description'), '   ');
      await tapAndSettle(tester, find.text(t('save')));

      expect(result, isTrue);
      final b = (await stored(tester)).singleWhere((a) => a.title == 'Karst B');
      expect(b.generalAreaIdentifier, 'KB');
      expect(b.description, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a title already taken keeps the dialog and what was '
        'typed', (tester) async {
      await openNew(tester);
      await tester.enterText(field('enter_surface_area_title'), 'Karst A');
      await tester.enterText(field('description'), 'Typed description');
      await tapAndSettle(tester, find.text(t('save')));

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text(t('surface_area_save_failed')), findsOneWidget);
      expect(find.text('Typed description'), findsOneWidget);
      expect(result, isNull);
      expect(await stored(tester), hasLength(1));
      await drainToasts(tester);
    });

    testWidgets('cancel answers false and stores nothing', (tester) async {
      await openNew(tester);
      await tester.enterText(field('enter_surface_area_title'), 'Karst C');
      await tapAndSettle(tester, find.text(t('cancel')));

      expect(result, isFalse);
      expect(await stored(tester), hasLength(1));
    });

    testWidgets('editing shows the stored values, offers the code batch '
        'and clearing the description stores none', (tester) async {
      final uuid = await real(
        tester,
        () => container
            .read(caveRepositoryProvider)
            .addSurfaceArea(
              title: 'Karst A',
              description: 'Invented description',
              generalAreaIdentifier: 'KA',
            ),
      );
      final existing = (await stored(
        tester,
      )).singleWhere((a) => a.uuid == uuid);
      await host(tester, (c) => SurfaceAreaDialog.show(c, existing: existing));

      expect(find.text('Karst A'), findsOneWidget);
      expect(find.text('KA'), findsOneWidget);
      expect(find.text('Invented description'), findsOneWidget);
      expect(find.text(t('generate_codes')), findsOneWidget);

      await tester.enterText(field('description'), '');
      await tapAndSettle(tester, find.text(t('save')));
      expect(result, isTrue);
      final after = (await stored(tester)).singleWhere((a) => a.uuid == uuid);
      expect(after.description, isNull);
      expect(after.generalAreaIdentifier, 'KA');
    });
  });
}

/// A [CaveRepository] whose area writes can be held back by the test.
class _GatedCaves extends CaveRepository {
  _GatedCaves(super.db, super.user, super.logger);

  Completer<void>? gate;

  @override
  Future<Uuid> addCaveArea(Uuid caveUuid, String title) async {
    await gate?.future;
    return super.addCaveArea(caveUuid, title);
  }
}
