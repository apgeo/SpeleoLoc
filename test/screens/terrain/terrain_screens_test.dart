import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/providers/terrain_area_providers.dart';
import 'package:speleoloc/screens/settings/terrain_areas_page.dart';
import 'package:speleoloc/screens/terrain/terrain_area_picker_page.dart';
import 'package:speleoloc/screens/terrain/terrain_rectangle_layer.dart';
import 'package:speleoloc/screens/terrain/terrain_squares_layer.dart';
import 'package:speleoloc/services/network/network_kind_probe.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_downloads.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_file.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_sizes.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_store.dart';
import 'package:speleoloc/services/terrain/areas/terrain_download_problem.dart';
import 'package:speleoloc/services/terrain/areas/terrain_grid.dart';
import 'package:speleoloc/services/terrain/areas/terrain_rectangle.dart';
import 'package:speleoloc/services/terrain/convert/fine_ground_part.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/terrain_areas/terrain_download_dialog.dart';
import 'package:speleoloc/widgets/terrain_areas/terrain_downloads_card.dart';

import '../../support/device_profiles.dart';
import '../../support/fake_server_ground_downloader.dart';
import '../../support/fake_terrain_downloader.dart';
import '../../support/invented_terrain_area.dart';
import '../../support/layout_harness.dart';
import '../../support/protection_marks.dart';
import '../../support/pump_app.dart';

class _Network implements NetworkKindProbe {
  NetworkKind kind = NetworkKind.wifi;

  @override
  Future<NetworkKind> current() async => kind;
}

/// Choosing ground on the map, and the list of what is on the phone. Every
/// place and area is invented; no map picture ever arrives here, as offline.
void main() {
  useLayoutHarness();

  final home = TerrainGrid.cellAt(45.9432, 24.9668)!;
  final homeBounds = TerrainGrid.boundsOf(home);
  final homeMiddle = LatLng(
    (homeBounds.south + homeBounds.north) / 2,
    (homeBounds.west + homeBounds.east) / 2,
  );

  late Directory root;
  late Directory areas;
  late AppDatabase db;
  late _Network network;
  late FakeTerrainDownloader downloader;
  late FakeServerGroundDownloader serverDownloader;
  late ProviderContainer container;

  setUp(() {
    root = Directory.systemTemp.createTempSync('terrain_screens_');
    areas = Directory(p.join(root.path, 'areas'))..createSync();
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => root.path);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    db = AppDatabase.forTesting(NativeDatabase.memory());
    network = _Network();
    downloader = FakeTerrainDownloader();
    serverDownloader = FakeServerGroundDownloader();
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        networkKindProbeProvider.overrideWithValue(network),
        terrainAreaStoreProvider.overrideWith(
          (ref) => TerrainAreaStore(() async => areas),
        ),
        terrainAreaDownloadsProvider.overrideWith(
          (ref) => TerrainAreaDownloads(
            downloader: downloader,
            serverDownloader: serverDownloader,
            network: ref.watch(terrainNetworkGateProvider),
            keepScreenOn: (_) async {},
          ),
        ),
      ],
    );
    initRootContainer(container);
  });
  tearDown(() async {
    container.dispose();
    await db.close();
    root.deleteSync(recursive: true);
  });

  String t(String key, [Map<String, String>? params]) =>
      LocServ.inst.t(key, params);

  Future<Uuid> addCave(String title, LatLng at) async {
    final cave = Uuid.v7();
    await db
        .into(db.caves)
        .insert(CavesCompanion.insert(uuid: cave, title: title));
    await db
        .into(db.cavePlaces)
        .insert(
          CavePlacesCompanion.insert(
            uuid: Uuid.v7(),
            caveUuid: cave,
            title: 'Entrance',
            latitude: Value(at.latitude),
            longitude: Value(at.longitude),
            isEntrance: const Value(1),
          ),
        );
    return cave;
  }

  Map<Object, TerrainSquare> squares(WidgetTester tester) => tester
      .widget<TerrainSquaresLayer>(find.byType(TerrainSquaresLayer))
      .squares;

  Future<void> tapAt(WidgetTester tester, LatLng point) async {
    final map = find.byType(FlutterMap);
    final camera = MapCamera.of(
      tester.element(find.byType(TerrainSquaresLayer)),
    );
    await tester.tapAt(
      tester.getTopLeft(map) + camera.latLngToScreenOffset(point),
    );
    // The map waits for a second tap before it takes this for one.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 100));
  }

  /// Lets the map's tile requests and their retries end within the test.
  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await settleWithRealTime(tester, rounds: 3);
    await tester.pump(const Duration(seconds: 10));
  }

  group('the map', () {
    testWidgets('chooses squares and says what they take', (tester) async {
      await pumpScreen(tester, container, const TerrainAreaPickerPage());
      expect(find.text(t('terrain_picker_tap')), findsOneWidget);
      expect(find.text(t('terrain_download')), findsNothing);

      await tapAt(tester, homeMiddle);
      expect(squares(tester), {home: const TerrainSquare(selected: true)});
      expect(
        find.text('1 square chosen: 7–14 MB to download, 2–17 MB kept'),
        findsOneWidget,
      );

      await tapAt(
        tester,
        LatLng(homeMiddle.latitude, homeMiddle.longitude + 0.352),
      );
      expect(
        find.text('2 squares chosen: 14–28 MB to download, 4–34 MB kept'),
        findsOneWidget,
      );

      await tapAt(tester, homeMiddle);
      expect(squares(tester), hasLength(1));
      await tester.tap(find.text(t('terrain_picker_clear')));
      await tester.pump();
      expect(squares(tester), isEmpty);
      await leave(tester);
    });

    testWidgets('says so when no picture arrives, and works without', (
      tester,
    ) async {
      await pumpScreen(tester, container, const TerrainAreaPickerPage());
      final notice = find.text(t('terrain_picker_tiles_unavailable'));
      for (var i = 0; i < 60 && notice.evaluate().isEmpty; i++) {
        await settleWithRealTime(tester, rounds: 1);
        await tester.pump(const Duration(seconds: 1));
      }
      expect(notice, findsOneWidget);
      await tapAt(tester, homeMiddle);
      expect(squares(tester)[home]!.selected, isTrue);
      await tester.tap(find.text(t('close')));
      await tester.pump();
      expect(notice, findsNothing);
      await leave(tester);
    });

    testWidgets('marks what is on the phone, and lets it be replaced', (
      tester,
    ) async {
      writeInventedArea(areas, home);
      await pumpScreen(tester, container, const TerrainAreaPickerPage());
      await settleWithRealTime(tester);
      expect(squares(tester), {
        home: const TerrainSquare(ground: SquareGround.fromService),
      });
      await tapAt(tester, homeMiddle);
      expect(squares(tester), {
        home: const TerrainSquare(
          ground: SquareGround.fromService,
          selected: true,
        ),
      });
      expect(
        find.text(
          LocServ.inst.plural('terrain_picker_again', 1, {'count': '1'}),
        ),
        findsOneWidget,
      );
      await leave(tester);
    });

    testWidgets('downloads what was chosen, once agreed to', (tester) async {
      await pumpScreen(tester, container, const TerrainAreaPickerPage());
      await tapAt(tester, homeMiddle);
      await tester.tap(find.text(t('terrain_download')));
      await settleWithRealTime(tester, rounds: 8);
      expect(find.byType(TerrainDownloadDialog), findsOneWidget);
      expect(find.textContaining('mapterhorn.com'), findsOneWidget);
      expect(find.text(t('terrain_download_mobile')), findsNothing);
      expect(downloader.begun, isEmpty);

      await tester.tap(
        find.descendant(
          of: find.byType(TerrainDownloadDialog),
          matching: find.text(t('terrain_download')),
        ),
      );
      await settleWithRealTime(tester);
      expect(downloader.begun, [home]);
      downloader.progress(43, 100);
      await tester.pump();
      expect(squares(tester), {home: const TerrainSquare(progress: 0.43)});
      expect(find.byType(LinearProgressIndicator), findsNWidgets(2));

      // It is on its way already.
      await tapAt(tester, homeMiddle);
      expect(squares(tester)[home]!.selected, isFalse);

      await tester.tap(find.byTooltip(t('terrain_download_cancel')));
      await settleWithRealTime(tester);
      expect(squares(tester), isEmpty);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      await leave(tester);
    });

    testWidgets('far out, a tap comes closer and chooses nothing', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await addCave('Invented West', const LatLng(45, 5));
        await addCave('Invented East', const LatLng(46, 40));
      });
      await pumpScreen(tester, container, const TerrainAreaPickerPage());
      expect(find.text(t('terrain_picker_zoom_in')), findsOneWidget);
      await tapAt(tester, const LatLng(45.5, 20));
      expect(squares(tester), isEmpty);
      expect(find.text(t('terrain_picker_zoom_in')), findsNothing);
      final camera = MapCamera.of(
        tester.element(find.byType(TerrainSquaresLayer)),
      );
      expect(camera.zoom, 8);
      await leave(tester);
    });

    testWidgets('shows the cave entrances, and leaves the map settings alone', (
      tester,
    ) async {
      const saved = {'base': 'osm', 'overlays': <String>[], 'zoom': 13.0};
      final config = container.read(configurationRepositoryProvider);
      await tester.runAsync(() async {
        await config.writeJson(mapScreenPrefsKey, saved);
        await addCave('Invented', homeMiddle);
      });
      await pumpScreen(tester, container, const TerrainAreaPickerPage());
      final circles = tester.widget<CircleLayer>(find.byType(CircleLayer));
      expect(circles.circles.single.point, homeMiddle);
      await leave(tester);
      expect(
        await tester.runAsync(() => config.readJson(mapScreenPrefsKey)),
        saved,
      );
    });
  });

  group('finer ground', () {
    final south = home.y * 16, west = home.x * 16;
    FineGroundPart part(int x0, int y0, int x1, int y1) => FineGroundPart(
      cell: home,
      startX: west + x0,
      startY: south + y0,
      endX: west + x1,
      endY: south + y1,
    );
    LatLng middle(int x, int y) {
      final b = TerrainRectangle.boundsOf(part(x, y, x, y));
      return LatLng((b.south + b.north) / 2, (b.west + b.east) / 2);
    }

    TerrainRectangle? drawn(WidgetTester tester) => tester
        .widget<TerrainRectangleLayer>(find.byType(TerrainRectangleLayer))
        .rectangle;

    MapController mapOf(WidgetTester tester) =>
        MapController.of(tester.element(find.byType(TerrainSquaresLayer)));

    Future<void> drag(WidgetTester tester, LatLng from, LatLng to) async {
      final corner = tester.getTopLeft(find.byType(FlutterMap));
      final camera = mapOf(tester).camera;
      Offset at(LatLng point) => corner + camera.latLngToScreenOffset(point);
      final finger = await tester.startGesture(at(from));
      for (var i = 1; i <= 8; i++) {
        await finger.moveTo(Offset.lerp(at(from), at(to), i / 8)!);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await finger.up();
      await tester.pump();
    }

    /// The map, near enough to tell the units apart, ready to be drawn on.
    Future<void> begin(WidgetTester tester, {double zoom = 11}) async {
      await pumpScreen(tester, container, const TerrainAreaPickerPage());
      await settleWithRealTime(tester);
      mapOf(tester).move(homeMiddle, zoom);
      await tester.pump();
      await tester.tap(find.text(t('terrain_fine_begin')));
      await tester.pump();
    }

    Finder text(String key) => find.text(t(key));

    testWidgets('is drawn by hand, sized before the download, and never '
        'proposed', (tester) async {
      await tester.runAsync(() => addCave('Invented', homeMiddle));
      await begin(tester);
      expect(drawn(tester), isNull, reason: 'though there is a cave');
      expect(text('terrain_fine_draw'), findsOneWidget);
      expect(text('terrain_download'), findsNothing);

      final before = mapOf(tester).camera.center;
      await drag(tester, middle(5, 5), middle(8, 8));
      expect(mapOf(tester).camera.center, before);
      expect(drawn(tester)!.parts, [part(5, 5, 8, 8)]);
      final size = TerrainAreaSizes.sum([
        TerrainAreaSizes.cell,
        TerrainAreaSizes.ofPart(part(5, 5, 8, 8)),
      ]);
      expect(
        find.text(
          '${size.minDownloadMb}–${size.maxDownloadMb} MB to download, '
          '${size.minKeptMb}–${size.maxKeptMb} MB kept',
        ),
        findsOneWidget,
      );
      expect(text('terrain_fine_squares_too'), findsOneWidget);

      await tester.tap(text('terrain_download'));
      await settleWithRealTime(tester);
      expect(text('terrain_fine_title'), findsOneWidget);
      expect(
        find.textContaining('sees exactly the rectangle you drew, about '),
        findsOneWidget,
      );
      expect(
        find.textContaining('says much more than a whole square does'),
        findsOneWidget,
      );
      expect(downloader.begun, isEmpty);
      await tester.tap(
        find.descendant(
          of: find.byType(TerrainDownloadDialog),
          matching: text('terrain_download'),
        ),
      );
      await settleWithRealTime(tester);
      expect(find.byType(TerrainRectangleLayer), findsNothing);
      downloader.finish();
      await settleWithRealTime(tester);
      expect(downloader.begun, [home, home]);
      expect(downloader.parts, [null, part(5, 5, 8, 8)]);
      downloader.finish(found: false);
      await settleWithRealTime(tester);
      expect(text('terrain_fine_none'), findsOneWidget);
      await leave(tester);
    });

    testWidgets('that holds the entrance of a protected cave says so', (
      tester,
    ) async {
      late Uuid cave;
      await tester.runAsync(() async {
        cave = await addCave('Invented', middle(7, 7));
        await markProtection(db, await addCave('Elsewhere', middle(1, 1)));
      });
      Future<void> ask() async {
        await begin(tester);
        await drag(tester, middle(5, 5), middle(8, 8));
        await tester.tap(text('terrain_download'));
        await settleWithRealTime(tester);
        expect(text('terrain_fine_title'), findsOneWidget);
      }

      await ask();
      expect(text('terrain_fine_protected'), findsNothing);
      expect(text('terrain_fine_protection_unknown'), findsNothing);
      await leave(tester);

      await tester.runAsync(() => leaveMarksMissing(db, cave));
      await ask();
      expect(text('terrain_fine_protection_unknown'), findsOneWidget);
      await leave(tester);

      await tester.runAsync(() => markProtection(db, cave));
      await ask();
      expect(text('terrain_fine_protected'), findsOneWidget);
      expect(text('terrain_fine_protection_unknown'), findsNothing);
      await leave(tester);
    });

    testWidgets('can be made smaller by a corner, on a square that is here', (
      tester,
    ) async {
      writeInventedArea(areas, home);
      await begin(tester);
      await drag(tester, middle(4, 4), middle(10, 10));
      expect(text('terrain_fine_squares_too'), findsNothing);
      final rect = drawn(tester)!;
      final before = TerrainAreaSizes.ofPart(rect.parts.single);

      // The handle of the north-east corner sits a little outside of it.
      final box = tester.getRect(
        find.descendant(
          of: find.byType(TerrainRectangleLayer),
          matching: find.byKey(const ValueKey(2)),
        ),
      );
      final to =
          tester.getTopLeft(find.byType(FlutterMap)) +
          mapOf(tester).camera.latLngToScreenOffset(middle(6, 5));
      final center = mapOf(tester).camera.center;
      await tester.dragFrom(box.center, to - box.center);
      await tester.pump();
      expect(mapOf(tester).camera.center, center, reason: 'the map stays');
      expect(drawn(tester)!.parts, [part(4, 4, 6, 5)]);
      final after = TerrainAreaSizes.ofPart(part(4, 4, 6, 5));
      expect(after.maxDownloadMb, lessThan(before.maxDownloadMb));
      expect(
        find.textContaining('${after.minDownloadMb}–${after.maxDownloadMb} MB'),
        findsOneWidget,
      );

      await tester.tap(text('terrain_fine_draw_again'));
      await tester.pump();
      expect(drawn(tester), isNull);
      await tester.tap(text('cancel'));
      await tester.pump();
      expect(text('terrain_fine_begin'), findsOneWidget);
      await leave(tester);
    });

    testWidgets('of half a country is not offered', (tester) async {
      await begin(tester, zoom: 7);
      final b = homeBounds;
      await drag(
        tester,
        LatLng(b.south - 1, b.west - 1),
        LatLng(b.north + 1, b.east + 1),
      );
      expect(drawn(tester)!.isTooLarge, isTrue);
      expect(text('terrain_fine_too_large'), findsOneWidget);
      expect(text('terrain_download'), findsNothing);
      await leave(tester);
    });

    testWidgets('is not asked for twice where there is none, nor where it is '
        'here', (tester) async {
      writeInventedArea(areas, home);
      writeInventedPart(areas, part(2, 2, 6, 6), found: false);
      writeInventedPart(areas, part(8, 8, 12, 12));
      await begin(tester);
      final layer = tester.widget<TerrainSquaresLayer>(
        find.byType(TerrainSquaresLayer),
      );
      expect(layer.finer, {part(2, 2, 6, 6): false, part(8, 8, 12, 12): true});
      await drag(tester, middle(3, 3), middle(5, 5));
      expect(text('terrain_fine_known_none'), findsOneWidget);
      expect(text('terrain_download'), findsNothing);
      await tester.tap(text('terrain_fine_draw_again'));
      await tester.pump();
      await drag(tester, middle(9, 9), middle(12, 12));
      expect(text('terrain_fine_held'), findsOneWidget);
      expect(text('terrain_download'), findsNothing);
      await leave(tester);
    });

    testWidgets('left without its square is not shown, and the square is '
        'offered', (tester) async {
      writeInventedPart(areas, part(8, 8, 12, 12));
      await begin(tester);
      await drag(tester, middle(9, 9), middle(11, 11));
      expect(text('terrain_fine_held'), findsNothing);
      expect(text('terrain_fine_lacks_square'), findsOneWidget);
      expect(find.textContaining('to download'), findsOneWidget);
      expect(text('terrain_download'), findsOneWidget);

      // Said and offered without a rectangle too.
      await tester.tap(text('cancel'));
      await tester.pump();
      expect(text('terrain_fine_lacks_square'), findsOneWidget);
      await tester.tap(text('terrain_fine_fetch_square'));
      await settleWithRealTime(tester, rounds: 3);
      await tester.tap(text('terrain_download').last);
      await settleWithRealTime(tester, rounds: 3);
      expect(downloader.begun, [home]);
      expect(downloader.parts, [null]);
      // Now it is on its way.
      expect(text('terrain_fine_lacks_square'), findsNothing);
      container.read(terrainAreaDownloadsProvider).cancelAll();
      await leave(tester);
    });

    testWidgets('that does not exist needs no square', (tester) async {
      writeInventedPart(areas, part(8, 8, 12, 12), found: false);
      await begin(tester);
      await drag(tester, middle(9, 9), middle(11, 11));
      expect(text('terrain_fine_known_none'), findsOneWidget);
      expect(text('terrain_download'), findsNothing);
      await tester.tap(text('cancel'));
      await tester.pump();
      expect(text('terrain_fine_lacks_square'), findsNothing);
      await leave(tester);
    });

    testWidgets('is listed after its square, and goes with it', (tester) async {
      final next = GroundTileId(home.z, home.x + 1, home.y);
      writeInventedPart(areas, part(8, 8, 12, 12));
      writeInventedPart(areas, part(2, 2, 6, 6), found: false);
      writeInventedArea(areas, home);
      writeInventedArea(areas, next);
      await pumpScreen(tester, container, const TerrainAreasPage());
      await settleWithRealTime(tester);
      expect(find.textContaining(t('terrain_fine_name')), findsNWidgets(2));
      expect(find.textContaining('None here, as asked on'), findsOneWidget);
      final squares = find.byIcon(Icons.terrain);
      final parts = find.byIcon(Icons.zoom_in);
      expect(squares, findsNWidgets(2));
      for (final i in [0, 1]) {
        final at = tester.getCenter(parts.at(i)).dy;
        expect(at, greaterThan(tester.getCenter(squares.at(0)).dy));
        expect(at, lessThan(tester.getCenter(squares.at(1)).dy));
      }

      // One rectangle alone.
      await tester.tap(parts.first);
      await tester.pumpAndSettle();
      await tester.tap(text('terrain_areas_delete'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining(t('terrain_areas_delete_finer')),
        findsNothing,
      );
      await tester.tap(text('delete'));
      await settleWithRealTime(tester, rounds: 12);
      expect(areas.listSync(), hasLength(3));

      await tester.tap(squares.first);
      await tester.pumpAndSettle();
      await tester.tap(text('terrain_areas_delete'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining(t('terrain_areas_delete_finer')),
        findsOneWidget,
      );
      await tester.tap(text('delete'));
      await settleWithRealTime(tester, rounds: 12);
      expect(areas.listSync(), hasLength(1));
    });

    for (final locale in ['en', 'ro']) {
      testWidgets('fits every device, in $locale', (tester) async {
        await tester.runAsync(() => LocServ.inst.setLocale(locale));
        addTearDown(() => LocServ.inst.setLocale('en'));
        for (final profile in deviceProfiles) {
          LayoutHarness.applyProfile(tester, profile);
          await begin(tester);
          final view = tester.getRect(find.byType(FlutterMap));
          expect(view.shortestSide, greaterThan(150), reason: profile.name);
          await drag(tester, middle(7, 7), middle(9, 9));
          expect(drawn(tester), isNotNull, reason: profile.name);
          await tester.ensureVisible(text('terrain_download'));
          await tester.tap(text('terrain_download'));
          await settleWithRealTime(tester, rounds: 3);
          expect(text('terrain_fine_title'), findsOneWidget);
          expect(tester.takeException(), isNull, reason: profile.name);
          await leave(tester);
        }
      });
    }
  });

  group('the squares', () {
    // What is drawn is counted, not looked at.
    int drawn(double zoom, Size size) {
      final canvas = TestRecordingCanvas();
      TerrainSquaresPainter(
        origin: Offset.zero,
        zoom: zoom,
        squares: {home: const TerrainSquare(ground: SquareGround.fromService)},
      ).paint(canvas, size);
      return canvas.invocations.length;
    }

    test('cost the same however many the map shows', () {
      const tablet = Size(1600, 2400);
      for (final zoom in [2.0, 5.0, 6.9]) {
        expect(drawn(zoom, tablet), lessThan(12), reason: '$zoom');
      }
      for (final zoom in [7.0, 9.0, 14.0]) {
        expect(drawn(zoom, tablet), lessThan(12), reason: '$zoom');
      }
    });

    testWidgets('lie where the map puts their corners', (tester) async {
      await pumpScreen(tester, container, const TerrainAreaPickerPage());
      final element = tester.element(find.byType(TerrainSquaresLayer));
      final camera = MapCamera.of(element);
      final canvas = TestRecordingCanvas();
      TerrainSquaresPainter(
        origin: camera.pixelOrigin,
        zoom: camera.zoom,
        squares: {home: const TerrainSquare(ground: SquareGround.fromService)},
      ).paint(canvas, camera.nonRotatedSize);
      final rect =
          canvas.invocations
                  .firstWhere((i) => i.invocation.memberName == #drawRect)
                  .invocation
                  .positionalArguments
                  .first
              as Rect;
      final corner = camera.latLngToScreenOffset(
        LatLng(homeBounds.north, homeBounds.west),
      );
      final opposite = camera.latLngToScreenOffset(
        LatLng(homeBounds.south, homeBounds.east),
      );
      expect((rect.topLeft - corner).distance, lessThan(0.01));
      expect((rect.bottomRight - opposite).distance, lessThan(0.01));
      await leave(tester);
    });
  });

  group('the download question', () {
    testWidgets('says what the site sees and what it is not told', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        container,
        const TerrainDownloadDialog(areas: 1, mayCost: false),
      );
      expect(
        find.textContaining(
          'sees which squares are asked for and, like any website, the '
          'internet address of this device',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('not told your name, or where in a square'),
        findsOneWidget,
      );
    });

    testWidgets('warns when it may use mobile data', (tester) async {
      network.kind = NetworkKind.mobile;
      await pumpScreen(tester, container, const TerrainAreaPickerPage());
      await tapAt(tester, homeMiddle);
      await tester.tap(find.text(t('terrain_download')));
      await settleWithRealTime(tester);
      expect(find.text(t('terrain_download_mobile')), findsOneWidget);
      await tester.tap(find.text(t('cancel')));
      await settleWithRealTime(tester);
      expect(downloader.begun, isEmpty);
      expect(squares(tester)[home]!.selected, isTrue);
      await leave(tester);
    });
  });

  group('the list', () {
    testWidgets('tells an area by its place and caves, with its credit', (
      tester,
    ) async {
      writeInventedArea(areas, home);
      await tester.runAsync(() => addCave('Invented Cave', homeMiddle));
      await pumpScreen(tester, container, const TerrainAreasPage());
      await settleWithRealTime(tester);
      expect(find.text('45.70–46.05° N, 24.96–25.31° E'), findsOneWidget);
      expect(find.textContaining('Caves: Invented Cave'), findsOneWidget);
      expect(find.textContaining('2026/03/04'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.terrain));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Invented survey, Nobody\nLicence: CC0\nhttps://example.org/survey',
        ),
        findsOneWidget,
      );
    });

    testWidgets('deletes an area only when asked twice', (tester) async {
      writeInventedArea(areas, home);
      await pumpScreen(tester, container, const TerrainAreasPage());
      await settleWithRealTime(tester);
      await tester.tap(find.byIcon(Icons.terrain));
      await tester.pumpAndSettle();
      await tester.tap(find.text(t('terrain_areas_delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(t('cancel')));
      await tester.pumpAndSettle();
      expect(areas.listSync(), hasLength(1));

      await tester.tap(find.text(t('terrain_areas_delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(t('delete')));
      await settleWithRealTime(tester, rounds: 12);
      expect(areas.listSync(), isEmpty);
      expect(find.text(t('terrain_areas_empty')), findsOneWidget);
    });

    testWidgets('deleting an area stops its new download', (tester) async {
      writeInventedArea(areas, home);
      await pumpScreen(tester, container, const TerrainAreasPage());
      await settleWithRealTime(tester);
      final downloads = container.read(terrainAreaDownloadsProvider)
        ..start([home], mayCost: false);
      await settleWithRealTime(tester);
      expect(downloader.begun, [home]);
      await tester.tap(find.byIcon(Icons.terrain));
      await settleWithRealTime(tester);
      await tester.tap(find.text(t('terrain_areas_delete')));
      await settleWithRealTime(tester);
      expect(downloads.items, isNotEmpty);
      await tester.tap(find.text(t('delete')));
      await settleWithRealTime(tester, rounds: 12);
      expect(downloads.items, isEmpty);
      expect(downloads.isRunning, isFalse);
      expect(areas.listSync(), isEmpty);
    });

    testWidgets('an area with a damaged part says so and can be fetched', (
      tester,
    ) async {
      writeInventedArea(areas, home);
      TerrainAreaFile.markDamaged(areas.listSync().single.path);
      await pumpScreen(tester, container, const TerrainAreasPage());
      await settleWithRealTime(tester);
      expect(
        find.textContaining(
          'Part of this area is damaged. '
          'Download it again when you have a connection.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining(t('terrain_areas_outdated')), findsNothing);
      await tester.tap(find.byIcon(Icons.warning_amber));
      await tester.pumpAndSettle();
      expect(find.text(t('terrain_areas_download_again')), findsOneWidget);
      expect(find.text(t('terrain_areas_credits')), findsOneWidget);
    });

    testWidgets('an unusable area can only be fetched again', (tester) async {
      File(
        p.join(areas.path, 'mapterhorn_13_${home.x}_${home.y}.area'),
      ).writeAsStringSync('of another version');
      await pumpScreen(tester, container, const TerrainAreasPage());
      await settleWithRealTime(tester);
      expect(find.textContaining(t('terrain_areas_outdated')), findsOneWidget);
      await tester.tap(find.byIcon(Icons.warning_amber));
      await tester.pumpAndSettle();
      expect(find.text(t('terrain_areas_download_again')), findsOneWidget);
    });
  });

  testWidgets('a failed download says why and can be tried again', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      container,
      const Scaffold(body: TerrainDownloadsCard()),
    );
    container.read(terrainAreaDownloadsProvider).start([home], mayCost: false);
    await settleWithRealTime(tester);
    downloader.fail(TerrainDownloadProblem.diskFull);
    await settleWithRealTime(tester);
    expect(find.text(t('terrain_problem_disk_full')), findsOneWidget);
    await tester.tap(find.text(t('retry')));
    await settleWithRealTime(tester);
    expect(find.byType(TerrainDownloadDialog), findsOneWidget);
    await tester.tap(find.text(t('terrain_download')));
    await settleWithRealTime(tester);
    expect(downloader.begun, [home, home]);
    downloader.finish();
    await settleWithRealTime(tester);
    expect(find.text(t('terrain_download_done')), findsOneWidget);
    await tester.tap(find.text(t('close')));
    await tester.pump();
    expect(find.byType(Card), findsNothing);
  });

  for (final locale in ['en', 'ro']) {
    testWidgets('both screens fit every device, in $locale', (tester) async {
      await tester.runAsync(() => LocServ.inst.setLocale(locale));
      addTearDown(() => LocServ.inst.setLocale('en'));
      writeInventedArea(areas, home);
      for (final profile in deviceProfiles) {
        LayoutHarness.applyProfile(tester, profile);
        for (final page in const [
          TerrainAreasPage(),
          TerrainAreaPickerPage(),
        ]) {
          await pumpScreen(tester, container, page);
          container.read(terrainAreaDownloadsProvider).start([
            for (var i = 1; i < 6; i++) TerrainGrid.cellAt(45, 20.0 + i)!,
          ], mayCost: true);
          await settleWithRealTime(tester, rounds: 3);
          if (page is TerrainAreaPickerPage) await tapAt(tester, homeMiddle);
          expect(
            tester.takeException(),
            isNull,
            reason: '${profile.name} ${page.runtimeType}',
          );
          container.read(terrainAreaDownloadsProvider).cancelAll();
          await leave(tester);
        }
      }
    });
  }
}
