import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;

import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/general_data/raster_map_form.dart';
import 'package:speleoloc/screens/general_data/raster_maps_page.dart';
import 'package:speleoloc/services/raster_map_repository.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/load_error_view.dart';

import '../../support/invented_beacons.dart';
import '../../support/layout_harness.dart';
import '../../support/pump_app.dart';
import '../../support/toast_host.dart';

/// A 1x1 PNG, generated for the test.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
  '60e6kgAAAABJRU5ErkJggg==',
);

/// The maps of a cave: listed in stored order, reordered by dragging, and
/// deleted after a question that names the pinned places the delete would
/// also unpin. A failed read or write says so instead of leaving a list that
/// looks empty or reordered.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late _FlakyMaps maps;
  late Directory documents;
  late Uuid cave;
  late Uuid place;
  late List<Uuid> mapIds;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        rasterMapRepositoryProvider.overrideWith(
          (ref) => maps = _FlakyMaps(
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

  /// A cave with a place and the maps called [titles], the first of them
  /// with a real picture and the rest without a file.
  Future<void> seed(WidgetTester tester, List<String> titles) async {
    documents = (await tester.runAsync(Directory.systemTemp.createTemp))!;
    addTearDown(() => documents.delete(recursive: true));
    mockPathProvider(documents: documents);
    await tester.runAsync(() async {
      (cave, place) = await seedPlace(container, 'Invented cave', 'Hall');
      mapIds = [];
      for (final (i, title) in titles.indexed) {
        final id = Uuid.v7();
        mapIds.add(id);
        await container
            .read(rasterMapRepositoryProvider)
            .addRasterMap(
              RasterMapsCompanion.insert(
                uuid: id,
                title: title,
                mapType: 'plane view',
                fileName: 'map$i.png',
                orderIndex: Value(i),
                caveUuid: cave,
              ),
            );
      }
      if (titles.isNotEmpty) {
        await File('${documents.path}/map0.png').writeAsBytes(_png);
      }
    });
  }

  Future<void> open(WidgetTester tester) =>
      pumpScreenWithToasts(tester, container, RasterMapsPage(caveUuid: cave));

  Future<List<String>> storedTitles(WidgetTester tester) async {
    final rows = await tester.runAsync(
      () => container.read(rasterMapRepositoryProvider).getRasterMaps(cave),
    );
    return [for (final r in rows!) r.title];
  }

  List<String> shownTitles(WidgetTester tester) => [
    for (final w in tester.widgetList<ListTile>(find.byType(ListTile)))
      (w.title! as Text).data!,
  ];

  Future<void> tapDelete(WidgetTester tester, int row) async {
    await tester.tap(find.byTooltip(t('delete_raster_map')).at(row));
    await settleWithRealTime(tester);
    await tester.pumpAndSettle();
  }

  group('list', () {
    testWidgets('shows the maps in stored order, with a picture where the '
        'file exists', (tester) async {
      await seed(tester, ['First', 'Second', 'Third']);
      await open(tester);
      // The picture decodes on the real event loop.
      await settleWithRealTime(tester);

      expect(shownTitles(tester), ['First', 'Second', 'Third']);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(LoadErrorView), findsNothing);
      expect(find.byIcon(Icons.broken_image), findsNWidgets(2));
    });

    testWidgets('a cave without maps shows an empty list and the add '
        'button', (tester) async {
      await seed(tester, []);
      await open(tester);
      expect(find.byType(ListTile), findsNothing);
      expect(find.byTooltip(t('add_raster_map')), findsOneWidget);
    });

    testWidgets('a map whose picture is gone opens its edit form instead of '
        'a viewer', (tester) async {
      await seed(tester, ['First', 'Second']);
      await open(tester);
      await tester.tap(find.text('Second'));
      await settleWithRealTime(tester);
      await tester.pumpAndSettle();
      expect(find.byType(RasterMapForm), findsOneWidget);
      await tester.pageBack();
      await settleWithRealTime(tester);
      await tester.pumpAndSettle();
      await drainToasts(tester);
    });

    testWidgets('a failed read says so and offers a retry', (tester) async {
      await seed(tester, ['First']);
      maps.failReads = true;
      await open(tester);

      expect(find.byType(LoadErrorView), findsOneWidget);
      expect(find.text('First'), findsNothing);

      maps.failReads = false;
      await tester.tap(find.text(t('retry')));
      await settleWithRealTime(tester);
      expect(find.byType(LoadErrorView), findsNothing);
      expect(find.text('First'), findsOneWidget);
    });
  });

  group('reorder mode', () {
    // Moves the row [title] down by [rows] rows in small steps, as a finger
    // does; one big jump is not seen as a drag across the other rows.
    Future<void> dragRow(WidgetTester tester, String title, int rows) async {
      final gesture = await tester.startGesture(
        tester.getCenter(find.text(title)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < rows * 6; i++) {
        await gesture.moveBy(const Offset(0, 10));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pumpAndSettle();
    }

    Future<void> enter(WidgetTester tester) async {
      await tester.tap(find.byTooltip(t('reorder_maps')));
      await tester.pumpAndSettle();
    }

    testWidgets('shows the hint, drops the row actions and blocks '
        'adding', (tester) async {
      await seed(tester, ['First', 'Second']);
      await open(tester);
      await enter(tester);

      expect(find.text(t('reorder_maps_hint')), findsOneWidget);
      expect(find.byType(ReorderableListView), findsOneWidget);
      expect(find.byTooltip(t('delete_raster_map')), findsNothing);
      expect(
        tester
            .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.add))
            .onPressed,
        isNull,
      );

      await tester.tap(find.byTooltip(t('reorder_maps_done')));
      await tester.pumpAndSettle();
      expect(find.byType(ReorderableListView), findsNothing);
      expect(find.byTooltip(t('delete_raster_map')), findsNWidgets(2));
    });

    testWidgets('dragging a row down stores the new order', (tester) async {
      await seed(tester, ['First', 'Second', 'Third']);
      await open(tester);
      await enter(tester);

      await dragRow(tester, 'First', 2);
      await settleWithRealTime(tester);

      expect(shownTitles(tester), ['Second', 'Third', 'First']);
      expect(await storedTitles(tester), ['Second', 'Third', 'First']);
    });

    testWidgets('a failed save puts the stored order back and says '
        'so', (tester) async {
      await seed(tester, ['First', 'Second', 'Third']);
      await open(tester);
      await enter(tester);

      maps.failOrder = true;
      await dragRow(tester, 'First', 2);
      await settleWithRealTime(tester);

      expect(find.text(t('raster_map_order_failed')), findsOneWidget);
      expect(shownTitles(tester), ['First', 'Second', 'Third']);
      expect(await storedTitles(tester), ['First', 'Second', 'Third']);
      await drainToasts(tester);
    });
  });

  group('delete', () {
    testWidgets('a map without pins is deleted after a plain '
        'question', (tester) async {
      await seed(tester, ['First', 'Second']);
      await open(tester);
      await tapDelete(tester, 0);

      expect(find.text('${t('delete')}?'), findsOneWidget);
      await tester.tap(find.text(t('yes')));
      await settleWithRealTime(tester);

      expect(shownTitles(tester), ['Second']);
      expect(await storedTitles(tester), ['Second']);
      expect(find.text(t('raster_map_deleted')), findsOneWidget);
      await drainToasts(tester);
    });

    testWidgets('cancelling keeps the map', (tester) async {
      await seed(tester, ['First', 'Second']);
      await open(tester);
      await tapDelete(tester, 0);
      await tester.tap(find.text(t('cancel')));
      await settleWithRealTime(tester);
      await tester.pumpAndSettle();

      expect(shownTitles(tester), ['First', 'Second']);
      expect(await storedTitles(tester), ['First', 'Second']);
    });

    testWidgets('a pinned map says how many pins go with it; cancel keeps '
        'map and pins', (tester) async {
      await seed(tester, ['First', 'Second']);
      await tester.runAsync(
        () => container
            .read(definitionRepositoryProvider)
            .saveDefinition(place, mapIds[0], 10, 20),
      );
      await open(tester);
      await tapDelete(tester, 0);

      expect(
        find.text(
          LocServ.inst.plural('raster_map_has_definitions', 1, {'count': '1'}),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text(t('cancel')));
      await settleWithRealTime(tester);
      await tester.pumpAndSettle();

      expect(await storedTitles(tester), ['First', 'Second']);
      final pins = await tester.runAsync(
        () => container
            .read(definitionRepositoryProvider)
            .countDefinitionsForRasterMap(mapIds[0]),
      );
      expect(pins, 1);
    });

    testWidgets('confirming removes the pins and the map', (tester) async {
      await seed(tester, ['First', 'Second']);
      await tester.runAsync(
        () => container
            .read(definitionRepositoryProvider)
            .saveDefinition(place, mapIds[0], 10, 20),
      );
      await open(tester);
      await tapDelete(tester, 0);
      await tester.tap(find.text(t('delete')));
      await settleWithRealTime(tester);

      expect(shownTitles(tester), ['Second']);
      final pins = await tester.runAsync(
        () => container
            .read(definitionRepositoryProvider)
            .countDefinitionsForRasterMap(mapIds[0]),
      );
      expect(pins, 0);
      await drainToasts(tester);
    });

    testWidgets('a failed delete says so, keeps the list and reports no '
        'deletion', (tester) async {
      await seed(tester, ['First', 'Second']);
      await open(tester);
      maps.failDelete = true;
      await tapDelete(tester, 0);
      await tester.tap(find.text(t('yes')));
      await settleWithRealTime(tester);

      expect(find.text(t('raster_map_delete_failed')), findsOneWidget);
      expect(find.text(t('raster_map_deleted')), findsNothing);
      expect(shownTitles(tester), ['First', 'Second']);
      await drainToasts(tester);
    });
  });

  testWidgets('going back reports whether anything changed', (tester) async {
    await seed(tester, ['First', 'Second']);
    final results = <Object?>[];
    await pumpScreenWithToasts(
      tester,
      container,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async => results.add(
            await Navigator.push<bool>(
              context,
              MaterialPageRoute(builder: (_) => RasterMapsPage(caveUuid: cave)),
            ),
          ),
          child: const Text('open'),
        ),
      ),
    );

    Future<void> openAndBack({bool delete = false}) async {
      await tester.tap(find.text('open'));
      await settleWithRealTime(tester);
      await tester.pumpAndSettle();
      if (delete) {
        await tapDelete(tester, 0);
        await tester.tap(find.text(t('yes')));
        await settleWithRealTime(tester);
      }
      await tester.pageBack();
      await tester.pumpAndSettle();
    }

    await openAndBack();
    await openAndBack(delete: true);
    expect(results, [false, true]);
    await drainToasts(tester);
  });
}

/// A [RasterMapRepository] whose reads and writes the test can fail.
class _FlakyMaps extends RasterMapRepository {
  _FlakyMaps(super.db, super.user, super.logger);

  bool failReads = false;
  bool failOrder = false;
  bool failDelete = false;

  @override
  Future<List<RasterMap>> getRasterMaps(Uuid caveUuid) async {
    if (failReads) throw StateError('invented failure');
    return super.getRasterMaps(caveUuid);
  }

  @override
  Future<void> updateRasterMapOrder(List<Uuid> orderedIds) async {
    if (failOrder) throw StateError('invented failure');
    return super.updateRasterMapOrder(orderedIds);
  }

  @override
  Future<void> deleteRasterMap(Uuid id) async {
    if (failDelete) throw StateError('invented failure');
    return super.deleteRasterMap(id);
  }
}
