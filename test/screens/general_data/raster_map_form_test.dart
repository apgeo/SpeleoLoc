import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/general_data/raster_map_form.dart';
import 'package:speleoloc/services/raster_map_repository.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/app_exceptions.dart';
import 'package:speleoloc/widgets/product_tour.dart';

/// Holds the add open until the test lets it through, as a slow database
/// would, so the form can be closed while the write is under way.
class _GatedRasterMaps extends RasterMapRepository {
  _GatedRasterMaps(super.db, super.currentUser, super.logger);

  final gate = Completer<void>();

  @override
  Future<void> addRasterMap(RasterMapsCompanion companion) async {
    await gate.future;
    await super.addRasterMap(companion);
  }
}

/// Writes that always fail, as a locked or full database would.
class _FailingRasterMaps extends RasterMapRepository {
  _FailingRasterMaps(super.db, super.currentUser, super.logger);

  int adds = 0;

  @override
  Future<void> addRasterMap(RasterMapsCompanion companion) async {
    adds++;
    throw const DbException('invented failure');
  }
}

/// The raster map form stores one map however often Save is tapped, says
/// when a write fails, and does not leave the pictures it copied behind
/// when they are replaced or the form is abandoned.
void main() {
  late Directory docs;
  late Directory source;
  late AppDatabase db;
  late ProviderContainer container;
  late Uuid caveUuid;
  late List<String> pickQueue;
  bool failWrites = false;
  bool gateWrites = false;
  _FailingRasterMaps? failing;
  _GatedRasterMaps? gated;

  setUp(() async {
    docs = await Directory.systemTemp.createTemp('speleoloc_rm_docs_');
    source = await Directory.systemTemp.createTemp('speleoloc_rm_picks_');
    pickQueue = [];
    failWrites = false;
    gateWrites = false;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async =>
          call.method == 'getApplicationDocumentsDirectory' ? docs.path : null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/image_picker'),
      (call) async => call.method == 'pickImage' ? pickQueue.removeAt(0) : null,
    );
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        rasterMapRepositoryProvider.overrideWith(
          (ref) => failWrites
              ? failing = _FailingRasterMaps(
                  db,
                  ref.read(currentUserServiceProvider),
                  ref.read(changeLoggerProvider),
                )
              : gateWrites
              ? gated = _GatedRasterMaps(
                  db,
                  ref.read(currentUserServiceProvider),
                  ref.read(changeLoggerProvider),
                )
              : RasterMapRepository(
                  db,
                  ref.read(currentUserServiceProvider),
                  ref.read(changeLoggerProvider),
                ),
        ),
      ],
    );
    initRootContainer(container);
    await setAutoToursDisabled(true);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    await docs.delete(recursive: true);
    await source.delete(recursive: true);
  });

  /// Lets real I/O and isolates finish between pumps.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<String> pickable(String name, String content) async {
    final f = File('${source.path}/$name');
    await f.writeAsString(content);
    return f.path;
  }

  late GlobalKey<NavigatorState> navigator;
  late Future<bool?> result;

  Future<void> openForm(WidgetTester tester) async {
    caveUuid = (await tester.runAsync(
      () => container.read(caveRepositoryProvider).addCave('Invented cave'),
    ))!;
    navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(navigatorKey: navigator, home: const Scaffold()),
      ),
    );
    result = navigator.currentState!.push<bool>(
      MaterialPageRoute(builder: (_) => RasterMapForm(caveUuid: caveUuid)),
    );
    await settle(tester);
  }

  Future<void> pick(WidgetTester tester, String name) async {
    pickQueue.add(
      (await tester.runAsync(() => pickable(name, 'invented picture $name')))!,
    );
    await tester.tap(find.widgetWithText(ElevatedButton, 'select_image'));
    await settle(tester);
  }

  List<File> storedImages() {
    final folder = Directory('${docs.path}/cave_$caveUuid');
    if (!folder.existsSync()) return [];
    return folder.listSync().whereType<File>().toList();
  }

  VoidCallback saveAction(WidgetTester tester) => tester
      .widget<ElevatedButton>(find.widgetWithText(ElevatedButton, 'save'))
      .onPressed!;

  testWidgets('a double tap on Save stores one map', (tester) async {
    await openForm(tester);
    await pick(tester, 'a.png');

    final save = saveAction(tester);
    save();
    save();
    await settle(tester);

    expect(tester.takeException(), isNull);
    expect(await result, isTrue);
    final maps = await tester.runAsync(
      () => container.read(rasterMapRepositoryProvider).getRasterMaps(caveUuid),
    );
    expect(maps, hasLength(1));
    // The stored map keeps its picture.
    expect(storedImages(), hasLength(1));
  });

  testWidgets('a failed write is reported and Save works again', (
    tester,
  ) async {
    failWrites = true;
    await openForm(tester);
    await pick(tester, 'a.png');

    saveAction(tester)();
    await settle(tester);

    expect(tester.takeException(), isNull);
    expect(failing!.adds, 1);
    expect(find.byType(RasterMapForm), findsOneWidget);
    expect(
      tester
          .widget<ElevatedButton>(find.widgetWithText(ElevatedButton, 'save'))
          .onPressed,
      isNotNull,
    );

    // Leave the form to finish the test's route.
    navigator.currentState!.pop();
    await settle(tester);
    expect(await result, isNull);
  });

  testWidgets('a replaced picture is removed, an abandoned one too', (
    tester,
  ) async {
    await openForm(tester);
    await pick(tester, 'a.png');
    expect(storedImages(), hasLength(1));

    await pick(tester, 'b.png');
    expect(storedImages(), hasLength(1), reason: 'the first pick is replaced');

    navigator.currentState!.pop();
    await settle(tester);

    expect(await result, isNull);
    expect(storedImages(), isEmpty, reason: 'nothing was saved');
  });

  testWidgets('leaving while the save is written keeps the stored picture', (
    tester,
  ) async {
    gateWrites = true;
    await openForm(tester);
    await pick(tester, 'a.png');

    saveAction(tester)();
    await settle(tester);
    // Back, or a jump through the app menu, while the write is under way.
    navigator.currentState!.pop();
    await settle(tester);
    gated!.gate.complete();
    await settle(tester);

    expect(tester.takeException(), isNull);
    final maps = await tester.runAsync(
      () => container.read(rasterMapRepositoryProvider).getRasterMaps(caveUuid),
    );
    expect(maps, hasLength(1));
    expect(storedImages(), hasLength(1), reason: 'the map keeps its picture');
    expect(File('${docs.path}/${maps!.single.fileName}').existsSync(), isTrue);
  });

  testWidgets('Back is held while the save is written', (tester) async {
    gateWrites = true;
    await openForm(tester);
    await pick(tester, 'a.png');

    saveAction(tester)();
    await settle(tester);
    expect(
      tester
          .widget<PopScope>(
            find.descendant(
              of: find.byType(RasterMapForm),
              matching: find.byWidgetPredicate((w) => w is PopScope),
            ),
          )
          .canPop,
      isFalse,
    );

    gated!.gate.complete();
    await settle(tester);
    expect(await result, isTrue);
  });

  group('replacing the picture of a map with points', () {
    late RasterMap map;
    late Uuid place;

    Uint8List png(int width, int height) =>
        img.encodePng(img.Image(width: width, height: height));

    /// Opens the form on a stored map whose 200 × 100 picture has one point
    /// at (50, 40).
    Future<void> openPinnedMap(WidgetTester tester) async {
      await tester.runAsync(() async {
        caveUuid = await container
            .read(caveRepositoryProvider)
            .addCave('Invented cave');
        final folder = Directory('${docs.path}/cave_$caveUuid');
        await folder.create(recursive: true);
        await File('${folder.path}/old.png').writeAsBytes(png(200, 100));
        final maps = container.read(rasterMapRepositoryProvider);
        await maps.addRasterMap(
          RasterMapsCompanion.insert(
            uuid: Uuid.v7(),
            title: 'Main passage',
            mapType: 'plane view',
            fileName: 'cave_$caveUuid/old.png',
            fileHash: const Value('invented-old-hash'),
            caveUuid: caveUuid,
          ),
        );
        map = (await maps.getRasterMaps(caveUuid)).single;
        final places = container.read(cavePlaceRepositoryProvider);
        await places.addCavePlace(caveUuid, 'Invented chamber');
        place = (await places.getCavePlaces(caveUuid)).single.uuid;
        await container
            .read(definitionRepositoryProvider)
            .saveDefinition(place, map.uuid, 50, 40);
      });
      navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(navigatorKey: navigator, home: const Scaffold()),
        ),
      );
      result = navigator.currentState!.push<bool>(
        MaterialPageRoute(
          builder: (_) => RasterMapForm(caveUuid: caveUuid, rasterMap: map),
        ),
      );
      await settle(tester);
    }

    Future<void> pickPng(WidgetTester tester, int width, int height) async {
      pickQueue.add(
        (await tester.runAsync(() async {
          final f = File('${source.path}/new_${width}x$height.png');
          await f.writeAsBytes(png(width, height));
          return f.path;
        }))!,
      );
      await tester.tap(find.widgetWithText(ElevatedButton, 'select_image'));
      await settle(tester);
    }

    Future<(int?, int?)> point(WidgetTester tester) async {
      final d = await tester.runAsync(
        () => container
            .read(definitionRepositoryProvider)
            .findDefinition(place, map.uuid),
      );
      return (d!.xCoordinate, d.yCoordinate);
    }

    Future<String> storedFileName(WidgetTester tester) async =>
        (await tester.runAsync(
          () => container
              .read(rasterMapRepositoryProvider)
              .getRasterMaps(caveUuid),
        ))!.single.fileName;

    testWidgets('warns, and moving the points scales them with the picture', (
      tester,
    ) async {
      await openPinnedMap(tester);
      await pickPng(tester, 400, 200);
      saveAction(tester)();
      await settle(tester);

      expect(find.text('raster_map_pins_title'), findsOneWidget);
      expect(find.text('raster_map_pins_scalable_other'), findsOneWidget);
      await tester.tap(find.text('raster_map_pins_scale'));
      await settle(tester);

      expect(await result, isTrue);
      expect(await point(tester), (100, 80));
      expect(await storedFileName(tester), isNot('cave_$caveUuid/old.png'));
    });

    testWidgets('keeping the points stores the picture and leaves them', (
      tester,
    ) async {
      await openPinnedMap(tester);
      await pickPng(tester, 400, 200);
      saveAction(tester)();
      await settle(tester);

      await tester.tap(find.text('raster_map_pins_keep'));
      await settle(tester);

      expect(await result, isTrue);
      expect(await point(tester), (50, 40));
      expect(await storedFileName(tester), isNot('cave_$caveUuid/old.png'));
    });

    testWidgets('cancel goes back to the form and saves nothing', (
      tester,
    ) async {
      await openPinnedMap(tester);
      await pickPng(tester, 400, 200);
      saveAction(tester)();
      await settle(tester);

      await tester.tap(find.text('cancel'));
      await settle(tester);

      expect(find.byType(RasterMapForm), findsOneWidget);
      expect(await point(tester), (50, 40));
      expect(await storedFileName(tester), 'cave_$caveUuid/old.png');
      navigator.currentState!.pop();
      await settle(tester);
    });

    testWidgets('a picture of another shape is warned of without moving', (
      tester,
    ) async {
      await openPinnedMap(tester);
      await pickPng(tester, 300, 300);
      saveAction(tester)();
      await settle(tester);

      expect(find.text('raster_map_pins_not_scalable_other'), findsOneWidget);
      expect(find.text('raster_map_pins_scale'), findsNothing);
      await tester.tap(find.text('raster_map_pins_keep'));
      await settle(tester);

      expect(await result, isTrue);
      expect(await point(tester), (50, 40));
    });

    testWidgets('a picture of the very same size asks nothing', (tester) async {
      await openPinnedMap(tester);
      await pickPng(tester, 200, 100);
      saveAction(tester)();
      await settle(tester);

      expect(find.text('raster_map_pins_title'), findsNothing);
      expect(await result, isTrue);
      expect(await point(tester), (50, 40));
    });
  });

  testWidgets('a cancelled picker changes nothing', (tester) async {
    await openForm(tester);
    await pick(tester, 'a.png');

    pickQueue.add('');
    // The mock answers null for a cancelled pick.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/image_picker'),
          (call) async => null,
        );
    await tester.tap(find.widgetWithText(ElevatedButton, 'select_image'));
    await settle(tester);

    expect(tester.takeException(), isNull);
    expect(storedImages(), hasLength(1));
    navigator.currentState!.pop();
    await settle(tester);
  });
}
