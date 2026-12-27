import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/device_storage_providers.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/providers/model_viewer_providers.dart';
import 'package:speleoloc/providers/terrain_area_providers.dart';
import 'package:speleoloc/providers/terrain_view_providers.dart';
import 'package:speleoloc/screens/cave_map/cave_map_page.dart';
import 'package:speleoloc/screens/cave_map/cave_map_place_info_card.dart';
import 'package:speleoloc/screens/terrain/terrain_area_picker_page.dart';
import 'package:speleoloc/screens/terrain/terrain_layers_sheet.dart';
import 'package:speleoloc/screens/terrain/terrain_message.dart';
import 'package:speleoloc/screens/terrain/terrain_squares_layer.dart';
import 'package:speleoloc/screens/terrain/terrain_view_button.dart';
import 'package:speleoloc/screens/terrain/terrain_view_page.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_file.dart';
import 'package:speleoloc/services/terrain/areas/terrain_rectangle.dart';
import 'package:speleoloc/services/terrain/convert/area_converter.dart';
import 'package:speleoloc/services/terrain/convert/area_plan.dart';
import 'package:speleoloc/services/terrain/convert/converted_tile.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/utils/file_utils.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/terrain_areas/terrain_download_dialog.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart'
    show LoadRequestParams;

import '../test/support/invented_ground.dart';
import '../test/support/invented_mbtiles.dart';
import 'support/cave_model_fixtures.dart';

/// The 3D terrain screen on a device, from the surface map to a cave drawn
/// in downloaded ground, with the real WebView, server, page and guard.
/// Android 8 or later. Run it with `--dart-define=FEATURE_TERRAIN_3D=true`.
///
/// Ground, cave and places are invented, the database is one in memory, and
/// the app itself is never started, so nothing real is shown or changed.
///
/// `--dart-define=TERRAIN_EXPECT_OFFLINE=true` makes a device that has a
/// network fail, for the run that shows the view needs none.
const _expectOffline = bool.fromEnvironment('TERRAIN_EXPECT_OFFLINE');

/// `--dart-define=TERRAIN_EXPECT_TOO_OLD=true` is for a device whose WebView
/// is older than the page can run on, as in the emulator images up to
/// Android 11, and runs only what is to be seen there.
const _expectTooOld = bool.fromEnvironment('TERRAIN_EXPECT_TOO_OLD');

/// `--dart-define=TERRAIN_HOLD_SECONDS=<n>` keeps each state on screen that
/// long after naming it in the log, for a look at the device.
const _holdSeconds = int.fromEnvironment('TERRAIN_HOLD_SECONDS');

/// A cell somewhere in the ocean; the hills on it are a formula.
const _cell = GroundTileId(9, 426, 384);
const _longitude = (426 + 0.5) * 180 / 512 - 180 + 0.003;
const _latitude = (384 + 0.5) * 180 / 512 - 90 + 0.003;

/// The picture every tile of an invented map shows: a frame and a cross, so
/// that one sees how it lies on the hills.
Uint8List _mapPicture(img.Color paper) {
  final picture = img.Image(width: 256, height: 256);
  img.fill(picture, color: paper);
  final ink = img.ColorRgb8(150, 60, 40);
  for (var i = 0; i < 256; i += 32) {
    final color = i == 0 ? ink : img.ColorRgb8(120, 140, 120);
    for (var d = 0; d < (i == 0 ? 4 : 2); d++) {
      img.drawLine(picture, x1: i + d, y1: 0, x2: i + d, y2: 255, color: color);
      img.drawLine(picture, x1: 0, y1: i + d, x2: 255, y2: i + d, color: color);
    }
  }
  return img.encodePng(picture);
}

/// Those near the cave, from far to near.
Iterable<SourceTileId> _tilesAround() sync* {
  for (var z = 8; z <= 14; z++) {
    final n = 1 << z;
    const latitude = _latitude * math.pi / 180;
    final x = ((_longitude + 180) / 360 * n).floor();
    final y =
        ((1 - math.log(math.tan(latitude) + 1 / math.cos(latitude)) / math.pi) /
                2 *
                n)
            .floor();
    for (var dx = -5; dx <= 5; dx++) {
      for (var dy = -5; dy <= 5; dy++) {
        yield SourceTileId(z, x + dx, y + dy);
      }
    }
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late ProviderContainer container;
  late Uuid cave;
  late Uuid entrance;
  var online = true;
  var mapRequests = 0;
  final onlinePicture = _mapPicture(img.ColorRgb8(190, 215, 240));

  String t(String key) => LocServ.inst.t(key);

  /// Puts the invented ground of [plan] on the device, once.
  Future<void> store(TerrainAreaPlan plan) async {
    final storage = await container
        .read(deviceStorageProvider)
        .noBackupDirectory();
    final folder = Directory(p.join(storage.path, 'terrain_areas'))
      ..createSync(recursive: true);
    final key = TerrainAreaKey(
      sourceId: 'mapterhorn',
      fullLevel: plan.fullLevel,
      cell: plan.cell,
      part: plan.part,
    );
    final file = File(p.join(folder.path, key.fileName));
    if (file.existsSync()) return;
    final area = TerrainAreaFile.create('${file.path}.new');
    var ground = 0;
    var pictures = 0;
    await for (final tile in const AreaConverter().convert(
      plan,
      (id) async => inventedSourceTile(id),
    )) {
      area.add(tile);
      tile is ConvertedGround ? ground++ : pictures++;
    }
    area
      ..finish(
        key,
        TerrainAreaInfo(
          created: DateTime.utc(2026, 3, 4, 12),
          credits: const [
            (
              text: 'Invented ground of no place',
              licence: 'CC0',
              link: 'https://example.org/ground',
            ),
          ],
          groundTiles: ground,
          pictureTiles: pictures,
        ),
      )
      ..close();
    File('${file.path}.new').renameSync(file.path);
  }

  /// Converted once for all the tests: it takes the device a while.
  Future<void> storeGround() => store(TerrainAreaPlan(_cell));

  /// Finer ground for a square of 3 × 3 units around the cave.
  Future<void> storeFinerGround() {
    final middle = TerrainRectangle.unitAt(_latitude, _longitude);
    GroundTileId unit(int by) =>
        GroundTileId(middle.z, middle.x + by, middle.y + by);
    return store(
      TerrainAreaPlan.fine(TerrainRectangle(unit(-1), unit(1)).parts.single),
    );
  }

  Future<void> storeCave() async {
    const name = 'invented_terrain_test.lox';
    File(
      await getDocumentsFilePath(name),
    ).writeAsBytesSync(base64Decode(testCaveLoxBase64));
    cave = Uuid.v7();
    entrance = Uuid.v7();
    await db
        .into(db.caves)
        .insert(CavesCompanion.insert(uuid: cave, title: 'Invented cave'));
    await db
        .into(db.cavePlaces)
        .insert(
          CavePlacesCompanion.insert(
            uuid: entrance,
            caveUuid: cave,
            title: 'Invented entrance',
            latitude: const Value(_latitude),
            longitude: const Value(_longitude),
            isEntrance: const Value(1),
            isMainEntrance: const Value(1),
          ),
        );
    final model = await container
        .read(documentationRepositoryProvider)
        .insertDocumentationFile(
          companion: DocumentationFilesCompanion.insert(
            uuid: Uuid.v7(),
            title: 'Invented survey',
            fileName: name,
            fileSize: 1,
            fileType: 'survey_model',
          ),
          parentLink: DocumentationGeofeatureLink(
            type: GeofeatureType.cave,
            geofeatureUuid: cave,
          ),
        );
    await container
        .read(placeStationMappingRepositoryProvider)
        .saveMapping(
          cavePlaceUuid: entrance,
          caveUuid: cave,
          documentationFileUuid: model,
          station: 'test_cave.main.1',
        );
  }

  Future<void> storeOtherCave() async {
    final other = Uuid.v7();
    await db
        .into(db.caves)
        .insert(CavesCompanion.insert(uuid: other, title: 'Other invention'));
    await db
        .into(db.cavePlaces)
        .insert(
          CavePlacesCompanion.insert(
            uuid: Uuid.v7(),
            caveUuid: other,
            title: 'Way in',
            latitude: const Value(_latitude + 0.0012),
            longitude: const Value(_longitude + 0.0009),
            isEntrance: const Value(1),
          ),
        );
  }

  setUp(() async {
    online = true;
    mapRequests = 0;
    // Map pictures that failed in one test would fail while the next builds.
    imageCache
      ..clear()
      ..clearLiveImages();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        // Stands in for the servers of the online maps on the 3D ground.
        terrainMapClientProvider.overrideWithValue(
          MockClient((_) async {
            mapRequests++;
            if (!online) throw http.ClientException('no network');
            return http.Response.bytes(onlinePicture, 200);
          }),
        ),
      ],
    );
    initRootContainer(container);
    await LocServ.inst.setLocale('en');
    await setAutoToursDisabled(true);
    await storeGround();
    await storeCave();
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> until(
    WidgetTester tester,
    bool Function() done,
    String what, {
    Duration timeout = const Duration(minutes: 3),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (!done()) {
      if (DateTime.now().isAfter(deadline)) fail('did not happen: $what');
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  bool seen(Finder finder) => finder.evaluate().isNotEmpty;

  /// Leaves the device time to draw [name], and whoever looks to look.
  Future<void> hold(WidgetTester tester, String name) async {
    if (_holdSeconds == 0) return;
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    debugPrint('TERRAIN SCREEN $name');
    for (var i = 0; i < _holdSeconds * 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// The surface map with the invented cave, its entrance tapped, and the
  /// 3D terrain opened from the card that comes up.
  Future<void> openFromMap(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          home: CaveMapPage(focusCaveUuids: {cave}),
        ),
      ),
    );
    final marker = find.byKey(ValueKey(entrance));
    await until(tester, () => seen(marker), 'the entrance on the map');
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(marker);
    final button = find.descendant(
      of: find.byType(CaveMapPlaceInfoCard),
      matching: find.descendant(
        of: find.byType(TerrainViewButton),
        matching: find.byType(IconButton),
      ),
    );
    await until(tester, () => seen(button), 'the button on the card');
    await hold(tester, 'map');
    await tester.tap(button);
    await until(tester, () => seen(find.byType(TerrainViewPage)), 'the page');
  }

  Future<void> drawn(WidgetTester tester) => until(tester, () {
    if (seen(find.text(t('terrain_view_failed_title')))) {
      fail(
        tester
            .widgetList<Text>(
              find.descendant(
                of: find.byType(TerrainMessage),
                matching: find.byType(Text),
              ),
            )
            .map((text) => text.data)
            .join(' / '),
      );
    }
    return seen(find.text(t('terrain_view_approximate'))) &&
        !seen(find.byType(LinearProgressIndicator));
  }, 'the cave drawn');

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  }

  testWidgets('an old WebView is told to be too old', (tester) async {
    await openFromMap(tester);
    await until(
      tester,
      () => seen(find.text(t('terrain_view_failed_too_old'))),
      'the reason',
    );
    expect(find.byType(WebViewWidget), findsNothing);
    await hold(tester, 'too-old');
    await leave(tester);
  }, skip: !_expectTooOld);

  testWidgets('from the surface map to a drawn cave', (tester) async {
    if (_expectOffline) {
      for (final host in ['1.1.1.1', '9.9.9.9']) {
        await expectLater(
          Socket.connect(host, 443, timeout: const Duration(seconds: 5)),
          throwsA(isA<SocketException>()),
          reason: 'the device has a network',
        );
      }
      debugPrint('TERRAIN offline: no way out');
    }
    final watch = Stopwatch()..start();
    await openFromMap(tester);
    await drawn(tester);
    debugPrint('TERRAIN map to drawn cave: ${watch.elapsedMilliseconds} ms');
    final web = tester.widget<WebViewWidget>(find.byType(WebViewWidget));
    debugPrint(
      'TERRAIN browser: '
      '${await web.platform.params.controller.getUserAgent()}',
    );
    await hold(tester, 'see-through');

    await tester.tap(find.text(t('terrain_view_cut')));
    await hold(tester, 'cut-away');
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
    ]);
    await hold(tester, 'landscape');
    await SystemChrome.setPreferredOrientations([]);
    await tester.pump(const Duration(seconds: 2));

    await tester.tap(find.text(t('terrain_view_adjust')));
    await tester.pump(const Duration(seconds: 1));
    for (var i = 0; i < 5; i++) {
      await tester.tap(find.byTooltip(t('terrain_adjust_east')));
      await tester.pump(const Duration(milliseconds: 200));
    }
    await hold(tester, 'move-turn');
    await tester.tap(find.text(t('save')));
    await until(
      tester,
      () => !seen(find.byTooltip(t('terrain_adjust_east'))),
      'the panel gone',
    );
    await drawn(tester);
    final saved = await db.select(db.caveModelPlacement).get();
    expect(saved.single.shiftEast, closeTo(5, 0.01));

    // The ground goes while it is being drawn.
    final store = container.read(terrainAreaStoreProvider);
    // Finer ground of an earlier run goes with it.
    final area = (await store.list()).firstWhere((area) => area.isUsableCell);
    final copy = File(area.path).copySync('${area.path}.kept');
    await store.delete(area.key);
    await until(
      tester,
      () => seen(find.text(t('terrain_view_no_ground_title'))),
      'the offer to download',
    );
    expect(find.byType(WebViewWidget), findsNothing);
    await hold(tester, 'no-ground');
    copy.renameSync(area.path);
    await leave(tester);
  }, skip: _expectTooOld);

  testWidgets('maps on the ground, other caves, and no network', (
    tester,
  ) async {
    await storeFinerGround();
    await storeOtherCave();
    final maps = Directory(
      p.join(p.dirname(await getDocumentsFilePath('x')), 'mbtiles'),
    )..createSync(recursive: true);
    final own = File(p.join(maps.path, 'invented_terrain_test.mbtiles'));
    if (own.existsSync()) own.deleteSync();
    writeInventedMbTiles(
      own.path,
      name: 'Invented own map',
      picture: _mapPicture(img.ColorRgb8(240, 224, 170)),
      maxZoom: 14,
      bounds:
          '${_longitude - 0.06},${_latitude - 0.05},'
          '${_longitude + 0.06},${_latitude + 0.05}',
      at: _tilesAround(),
    );
    addTearDown(own.deleteSync);

    await openFromMap(tester);
    await drawn(tester);
    await hold(tester, 'other-caves-finer-ground');

    Future<void> choose(String name) async {
      await tester.tap(find.byTooltip(t('terrain_layers')));
      await until(tester, () => seen(find.text(name)), 'the layers');
      await tester.pump(const Duration(seconds: 1));
      await hold(tester, 'panel');
      await tester.ensureVisible(find.text(name));
      await tester.pump(const Duration(seconds: 1));
      await hold(tester, 'panel-at-${name.replaceAll(' ', '-')}');
      await tester.tap(find.text(name));
      await tester.pump(const Duration(milliseconds: 500));
      Navigator.of(tester.element(find.byType(TerrainLayersPanel))).pop();
      await tester.pump(const Duration(seconds: 1));
    }

    await choose('Invented own map');
    await hold(tester, 'own-map');

    await choose('OpenStreetMap');
    await until(tester, () => mapRequests > 3, 'the page asking for the map');
    await hold(tester, 'online-map');
    expect(online, isTrue);

    // The next pictures do not come.
    online = false;
    await choose('OpenTopoMap');
    final note = find.text(
      LocServ.inst.t('terrain_layers_offline', {'map': 'OpenTopoMap'}),
    );
    await until(tester, () => seen(note), 'the note');
    await hold(tester, 'offline');
    online = true;
    await tester.tap(find.text(t('retry')));
    await tester.pump(const Duration(seconds: 1));
    expect(note, findsNothing);
    await tester.tap(find.byIcon(Icons.copyright));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('OpenTopoMap'), findsOneWidget);
    await hold(tester, 'credits');
    await leave(tester);
  }, skip: _expectTooOld);

  testWidgets('a rectangle for finer ground is drawn on the map', (
    tester,
  ) async {
    await storeFinerGround();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          debugShowCheckedModeBanner: false,
          home: TerrainAreaPickerPage(),
        ),
      ),
    );
    final begin = find.text(t('terrain_fine_begin'));
    await until(tester, () => seen(begin), 'the map');
    MapController.of(
      tester.element(find.byType(TerrainSquaresLayer)),
    ).move(const LatLng(_latitude, _longitude), 11);
    await tester.pump(const Duration(seconds: 1));
    await hold(tester, 'squares');
    await tester.tap(begin);
    await tester.pump(const Duration(seconds: 1));
    await hold(tester, 'draw');
    final map = tester.getRect(find.byType(FlutterMap));
    await tester.timedDragFrom(
      map.center + const Offset(-120, -60),
      const Offset(200, 160),
      const Duration(seconds: 1),
    );
    await tester.pump(const Duration(seconds: 1));
    final download = find.text(t('terrain_download'));
    expect(download, findsOneWidget);
    await hold(tester, 'rectangle');
    await tester.tap(download);
    await until(
      tester,
      () => seen(find.text(t('terrain_fine_title'))),
      'the question',
    );
    await tester.pump(const Duration(seconds: 1));
    await hold(tester, 'question');
    await tester.tap(
      find.descendant(
        of: find.byType(TerrainDownloadDialog),
        matching: find.text(t('cancel')),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await leave(tester);
  });

  // The first address ends the renderer as a fault of its own would, the
  // second as Android does when it wants the memory back.
  for (final address in ['chrome://crash', 'chrome://kill']) {
    testWidgets('$address leaves an error, and retry draws again', (
      tester,
    ) async {
      await openFromMap(tester);
      await drawn(tester);
      final before = tester.widget<WebViewWidget>(find.byType(WebViewWidget));
      await before.platform.params.controller.loadRequest(
        LoadRequestParams(uri: Uri.parse(address)),
      );
      await until(
        tester,
        () => seen(find.text(t('terrain_view_failed_renderer'))),
        'the error',
        timeout: const Duration(seconds: 30),
      );
      expect(find.byType(WebViewWidget), findsNothing);
      await hold(tester, 'renderer-gone');

      // Android tells every view in turn; one without the guard would end
      // the app about now.
      await tester.pump(const Duration(seconds: 3));
      await tester.tap(find.text(t('retry')));
      await until(tester, () => seen(find.byType(WebViewWidget)), 'a new view');
      await drawn(tester);
      final after = tester.widget<WebViewWidget>(find.byType(WebViewWidget));
      expect(
        after.platform.params.controller,
        isNot(before.platform.params.controller),
      );
      debugPrint('TERRAIN survived $address');
      await leave(tester);
    }, skip: _expectTooOld);
  }
}
