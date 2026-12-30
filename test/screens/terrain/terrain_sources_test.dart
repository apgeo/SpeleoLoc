import 'dart:async';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/providers/terrain_area_providers.dart';
import 'package:speleoloc/providers/terrain_view_providers.dart';
import 'package:speleoloc/screens/settings/terrain_areas_page.dart';
import 'package:speleoloc/screens/terrain/terrain_area_picker_page.dart';
import 'package:speleoloc/screens/terrain/terrain_rectangle_bar.dart';
import 'package:speleoloc/screens/terrain/terrain_squares_layer.dart';
import 'package:speleoloc/screens/terrain/terrain_view_page.dart';
import 'package:speleoloc/services/network/network_kind_probe.dart';
import 'package:speleoloc/services/terrain/areas/ground_wish.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_store.dart';
import 'package:speleoloc/services/terrain/areas/terrain_download_problem.dart';
import 'package:speleoloc/services/terrain/areas/terrain_grid.dart';
import 'package:speleoloc/services/terrain/areas/terrain_rectangle.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_command.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_event.dart';
import 'package:speleoloc/state/ground_wish_notifier.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/terrain_areas/ground_wish_setting.dart';
import 'package:speleoloc/widgets/terrain_areas/terrain_download_dialog.dart';
import 'package:speleoloc/widgets/terrain_areas/terrain_source_dialog.dart';

import '../../support/device_profiles.dart';
import '../../support/invented_installation.dart';
import '../../support/invented_terrain_area.dart';
import '../../support/layout_harness.dart';
import '../../support/pump_app.dart';
import '../../support/terrain_view_fixture.dart';

/// Ground of the caver's own installation beside that of the open service:
/// where each is offered, what is said, and that a phone without an
/// installation hears nothing of it. All of it is invented.
void main() {
  useLayoutHarness();

  final home = TerrainViewFixture.home;
  final east = TerrainViewFixture.neighbour;
  late TerrainViewFixture phone;
  late InventedInstallation club;
  late ProviderContainer container;

  void use(TerrainViewFixture fixture) {
    phone = fixture;
    container = phone.container;
    addTearDown(phone.dispose);
  }

  /// The phone with [club] set up on it.
  void withServer() {
    club = InventedInstallation();
    use(TerrainViewFixture(installation: club));
  }

  String t(String key, [Map<String, String>? params]) =>
      LocServ.inst.t(key, params);
  Finder text(String key, [Map<String, String>? params]) =>
      find.text(t(key, params));
  const onServer = {'site': 'club.example.org'};
  const elsewhere = {'site': 'mapterhorn.com'};

  LatLng middleOf(GroundTileId cell) {
    final b = TerrainGrid.boundsOf(cell);
    return LatLng((b.south + b.north) / 2, (b.west + b.east) / 2);
  }

  Future<void> wish(WidgetTester tester, GroundWish wish) => tester.runAsync(
    () => container
        .read(configurationRepositoryProvider)
        .writeString(terrainGroundWishKey, wish.name),
  );

  Map<Object, TerrainSquare> squares(WidgetTester tester) => tester
      .widget<TerrainSquaresLayer>(find.byType(TerrainSquaresLayer))
      .squares;

  Future<void> tapSquare(WidgetTester tester, GroundTileId cell) async {
    final camera = MapCamera.of(
      tester.element(find.byType(TerrainSquaresLayer)),
    );
    await tester.tapAt(
      tester.getTopLeft(find.byType(FlutterMap)) +
          camera.latLngToScreenOffset(middleOf(cell)),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> openMap(WidgetTester tester) async {
    await pumpScreen(tester, container, const TerrainAreaPickerPage());
    await settleWithRealTime(tester);
  }

  Future<void> choose(WidgetTester tester, Set<GroundTileId> cells) async {
    await openMap(tester);
    for (final cell in cells) {
      await tapSquare(tester, cell);
    }
    await tester.tap(text('terrain_download'));
    await settleWithRealTime(tester);
  }

  Future<void> agree(WidgetTester tester) async {
    final button = find.descendant(
      of: find.byType(TerrainDownloadDialog),
      matching: text('terrain_download'),
    );
    await tester.ensureVisible(button);
    await tester.tap(button);
    await settleWithRealTime(tester);
  }

  Future<void> leave(WidgetTester tester) async {
    container.read(terrainAreaDownloadsProvider).cancelAll();
    await tester.pumpWidget(const SizedBox.shrink());
    await settleWithRealTime(tester, rounds: 3);
    await tester.pump(const Duration(seconds: 10));
  }

  group('a phone without an installation', () {
    setUp(() => use(TerrainViewFixture()));

    testWidgets('is asked nothing new', (tester) async {
      phone.addGround();
      await choose(tester, {home});
      expect(find.byType(TerrainSourceDialog), findsNothing);
      expect(text('terrain_download_privacy', elsewhere), findsOneWidget);
      await agree(tester);
      expect(phone.downloader.begun, [home]);
      await leave(tester);

      await pumpScreen(tester, container, const TerrainAreasPage());
      await settleWithRealTime(tester);
      expect(find.byType(GroundWishSetting), findsNothing);
      expect(find.textContaining('SilexGIS'), findsNothing);
      expect(
        find.textContaining(t('terrain_areas_from', {'source': ''})),
        findsNothing,
      );
      await leave(tester);
    });

    test('nor is one whose view is not offered', () async {
      Future<Object?> asker({required bool offered}) async {
        final gate = ProviderContainer(
          overrides: [
            appDatabaseProvider.overrideWithValue(phone.db),
            terrainViewOfferedProvider.overrideWith((_) => offered),
          ],
        );
        addTearDown(gate.dispose);
        return gate.read(silexgisTerrainGroundsProvider.future);
      }

      expect(await asker(offered: true), isNotNull);
      expect(await asker(offered: false), isNull);
    });
  });

  group('a download', () {
    setUp(withServer);

    testWidgets('names the server it asks, which knows the caver', (
      tester,
    ) async {
      await wish(tester, GroundWish.silexgis);
      await choose(tester, {home});
      expect(text('terrain_server_privacy', onServer), findsOneWidget);
      expect(find.textContaining('mapterhorn.com'), findsNothing);
      expect(find.byType(RadioListTile<int>), findsNothing);
      await agree(tester);
      expect(phone.downloader.begun, isEmpty);
      expect(phone.serverDownloader.begun.single.cell, home);
      await leave(tester);
    });

    group('of ground on another host', () {
      const tiles = {'site': 'tiles.example'};
      setUp(
        () => club.grounds = [
          InventedInstallation.ground(url: 'https://tiles.example/g/'),
        ],
      );

      testWidgets('names it, and leaves it alone until the yes', (
        tester,
      ) async {
        await wish(tester, GroundWish.silexgis);
        await choose(tester, {home});
        expect(text('terrain_source_unchecked', tiles), findsOneWidget);
        expect(text('terrain_download_privacy', tiles), findsOneWidget);
        expect(phone.serverDownloader.asked, isEmpty);
        await tester.tap(text('cancel'));
        await settleWithRealTime(tester);
        expect(phone.serverDownloader.asked, isEmpty);

        await tester.tap(text('terrain_download'));
        await settleWithRealTime(tester);
        await agree(tester);
        expect(phone.serverDownloader.asked, ['tiles.example']);
        expect(phone.serverDownloader.begun.single.cell, home);
        await leave(tester);
      });

      testWidgets('says that it lacks the place, and offers the open service', (
        tester,
      ) async {
        phone.serverDownloader.tiles['g-1'] = {};
        await wish(tester, GroundWish.silexgis);
        await choose(tester, {home});
        await agree(tester);
        expect(
          text('terrain_source_not_there', {
            ...tiles,
            'other': 'mapterhorn.com',
          }),
          findsOneWidget,
        );
        expect(text('terrain_download_privacy', elsewhere), findsOneWidget);
        expect(phone.serverDownloader.begun, isEmpty);
        await agree(tester);
        expect(phone.downloader.begun, [home]);
        await leave(tester);
      });

      testWidgets('says that it did not answer', (tester) async {
        phone.serverDownloader.unanswered.add('g-1');
        await choose(tester, {home});
        await agree(tester);
        expect(
          text('terrain_source_silent', {...tiles, 'other': 'mapterhorn.com'}),
          findsOneWidget,
        );
        await leave(tester);
      });

      testWidgets('asks again when it has only some of the squares', (
        tester,
      ) async {
        phone.serverDownloader.tiles['g-1'] = {home};
        await choose(tester, {home, east});
        await agree(tester);
        expect(phone.serverDownloader.begun, isEmpty);
        expect(find.textContaining('1/2'), findsOneWidget);
        await agree(tester);
        expect(phone.serverDownloader.asked, hasLength(1));
        expect(phone.serverDownloader.begun.single.cell, home);
        await leave(tester);
      });

      testWidgets('need not be waited for once it is asked', (tester) async {
        phone.serverDownloader.answers = Completer<void>().future;
        await choose(tester, {home});
        await agree(tester);
        expect(text('terrain_source_asking_site', tiles), findsOneWidget);
        await tester.tap(text('terrain_source_skip', {'source': 'Mapterhorn'}));
        await settleWithRealTime(tester);
        await agree(tester);
        expect(phone.serverDownloader.begun, isEmpty);
        expect(phone.downloader.begun, [home]);
        await leave(tester);
      });
    });

    testWidgets('need not wait for the server', (tester) async {
      phone.serverDownloader.answers = Completer<void>().future;
      await wish(tester, GroundWish.silexgis);
      await choose(tester, {home});
      expect(text('terrain_source_asking'), findsOneWidget);
      await tester.tap(text('cancel'));
      await settleWithRealTime(tester);
      expect(find.byType(TerrainSourceDialog), findsNothing);

      await tester.tap(text('terrain_download'));
      await settleWithRealTime(tester);
      await tester.tap(text('terrain_source_skip', {'source': 'Mapterhorn'}));
      await settleWithRealTime(tester);
      // The server may well have ground there.
      expect(text('terrain_source_fallback', elsewhere), findsNothing);
      expect(text('terrain_download_privacy', elsewhere), findsOneWidget);
      await agree(tester);
      expect(phone.downloader.begun, [home]);
      await leave(tester);
    });

    testWidgets('lets less come unasked where that costs money', (
      tester,
    ) async {
      await choose(tester, {home});
      await leave(tester);
      phone.network = NetworkKind.mobile;
      await choose(tester, {home});
      expect(text('terrain_download_mobile'), findsOneWidget);
      final [free, costly] = phone.serverDownloader.allowed;
      expect(free, lessThanOrEqualTo(512 * 1024));
      expect(costly, lessThanOrEqualTo(64 * 1024));
      await leave(tester);
    });

    testWidgets('asks where from until told otherwise, and says what goes '
        'with each', (tester) async {
      await choose(tester, {home});
      expect(find.byType(RadioListTile<int>), findsNWidgets(2));
      expect(find.textContaining('Invented region model'), findsOneWidget);
      expect(text('terrain_server_privacy', onServer), findsOneWidget);
      await tester.tap(find.text('Mapterhorn'));
      await tester.pump();
      expect(text('terrain_server_privacy', onServer), findsNothing);
      expect(text('terrain_download_privacy', elsewhere), findsOneWidget);
      await agree(tester);
      expect(phone.serverDownloader.begun, isEmpty);
      expect(phone.downloader.begun, [home]);
      await leave(tester);
    });

    testWidgets('goes to the open service unasked when set to', (tester) async {
      await wish(tester, GroundWish.mapterhorn);
      await choose(tester, {home});
      expect(find.byType(TerrainSourceDialog), findsNothing);
      expect(text('terrain_download_privacy', elsewhere), findsOneWidget);
      await leave(tester);
    });

    testWidgets('falls back to the open service, and says so', (tester) async {
      await wish(tester, GroundWish.silexgis);
      phone.serverDownloader.tiles['g-1'] = {};
      await choose(tester, {home});
      expect(text('terrain_source_fallback', elsewhere), findsOneWidget);
      expect(text('terrain_download_privacy', elsewhere), findsOneWidget);
      await agree(tester);
      expect(phone.downloader.begun, [home]);
      await leave(tester);

      club.reachable = false;
      container.invalidate(offeredGroundsProvider);
      await choose(tester, {east});
      expect(text('terrain_source_fallback', elsewhere), findsOneWidget);
      await leave(tester);
    });

    testWidgets('leaves the squares the server lacks chosen', (tester) async {
      phone.serverDownloader.tiles['g-1'] = {home};
      await choose(tester, {home, east});
      expect(
        text('terrain_source_partly', {
          'server': 'Clubul Speo Example',
          'count': '1',
          'total': '2',
          ...elsewhere,
        }),
        findsOneWidget,
      );
      await agree(tester);
      expect(phone.serverDownloader.begun.single.cell, home);
      expect(squares(tester)[home]!.selected, isFalse);
      expect(squares(tester)[east]!.selected, isTrue);
      await leave(tester);
    });

    testWidgets('takes the ground with the most of the squares, and then the '
        'one the server draws', (tester) async {
      club.grounds = [
        InventedInstallation.ground(id: 'little', isDrawn: true),
        InventedInstallation.ground(id: 'most'),
        InventedInstallation.ground(id: 'drawn', isDrawn: true),
      ];
      phone.serverDownloader.tiles['little'] = {home};
      await wish(tester, GroundWish.silexgis);
      await choose(tester, {home, east});
      await agree(tester);
      expect(
        phone.serverDownloader.begun.first.ground.origin.groundId,
        'drawn',
      );
      await leave(tester);
    });

    testWidgets('says that ground of another source stays, and that the older '
        'copy of the same goes', (tester) async {
      final old = inventedServerGround(version: 'v-0');
      phone
        ..addGround()
        ..addServerGround(old)
        // The server had this one beside it, and has it no longer.
        ..addServerGround(inventedServerGround(id: 'g-0'));
      await choose(tester, {home});
      expect(text('terrain_source_both_kept'), findsOneWidget);
      expect(text('terrain_source_replaces'), findsOneWidget);
      await agree(tester);
      expect(
        phone.serverDownloader.begun.single.replaced.single.sourceId,
        old.sourceId,
      );
      await leave(tester);
    });

    testWidgets('that failed is tried again where it came from', (
      tester,
    ) async {
      await wish(tester, GroundWish.silexgis);
      await choose(tester, {home});
      await agree(tester);
      await wish(tester, GroundWish.mapterhorn);
      phone.serverDownloader.fail(TerrainDownloadProblem.groundGone);
      await settleWithRealTime(tester);
      expect(text('terrain_problem_ground_gone'), findsOneWidget);
      await tester.tap(text('retry'));
      await settleWithRealTime(tester);
      expect(text('terrain_server_privacy', onServer), findsOneWidget);
      await agree(tester);
      expect(phone.serverDownloader.begun, hasLength(2));
      await leave(tester);
    });
  });

  group('what is on the phone', () {
    setUp(withServer);

    testWidgets('is told by its source; out of date only when the server '
        'says so', (tester) async {
      phone
        ..addGround(east)
        ..addServerGround(inventedServerGround());
      Future<void> show() async {
        container.invalidate(offeredGroundsProvider);
        await pumpScreen(tester, container, const TerrainAreasPage());
        await settleWithRealTime(tester);
      }

      final outOfDate = find.textContaining(t('terrain_areas_out_of_date'));
      await show();
      expect(find.byType(GroundWishSetting), findsOneWidget);
      expect(find.textContaining('From Clubul Speo Example'), findsOneWidget);
      expect(find.textContaining('From Mapterhorn'), findsOneWidget);
      expect(outOfDate, findsNothing);
      await leave(tester);

      club
        ..grounds = [InventedInstallation.ground(version: 'v-2')]
        ..reachable = false;
      await show();
      expect(outOfDate, findsNothing);
      expect(find.byType(GroundWishSetting), findsNothing);
      await leave(tester);

      club.reachable = true;
      await show();
      expect(outOfDate, findsOneWidget);
      await leave(tester);
    });

    testWidgets('the setting is kept', (tester) async {
      await pumpScreen(tester, container, const TerrainAreasPage());
      await settleWithRealTime(tester);
      await tester.tap(text('terrain_wish_mapterhorn'));
      await settleWithRealTime(tester);
      expect(
        container.read(groundWishProvider).valueOrNull,
        GroundWish.mapterhorn,
      );
      expect(
        await tester.runAsync(
          () => container
              .read(configurationRepositoryProvider)
              .readString(terrainGroundWishKey),
        ),
        'mapterhorn',
      );
      await leave(tester);
    });

    testWidgets('the map tells the sources apart and says they do not join', (
      tester,
    ) async {
      phone
        ..addGround(east)
        ..addServerGround(inventedServerGround());
      await openMap(tester);
      expect(squares(tester)[home]!.ground, SquareGround.fromServer);
      expect(squares(tester)[east]!.ground, SquareGround.fromService);
      expect(text('terrain_picker_two_sources'), findsOneWidget);
      expect(text('terrain_picker_out_of_date'), findsNothing);
      // What it takes depends on the source, which is chosen later.
      await tapSquare(tester, home);
      expect(find.text('1 square chosen'), findsOneWidget);
      await leave(tester);

      club.grounds = [InventedInstallation.ground(id: 'g-2')];
      container.invalidate(offeredGroundsProvider);
      await openMap(tester);
      expect(squares(tester)[home]!.ground, SquareGround.outOfDate);
      expect(text('terrain_picker_out_of_date'), findsOneWidget);
      await leave(tester);
    });

    testWidgets('the map says so too of two versions of one ground, and not '
        'of one alone', (tester) async {
      phone.addServerGround(inventedServerGround());
      await openMap(tester);
      expect(text('terrain_picker_two_sources'), findsNothing);
      await leave(tester);

      phone.addServerGround(inventedServerGround(version: 'v-0'), cell: east);
      container.invalidate(terrainAreasProvider);
      await openMap(tester);
      expect(text('terrain_picker_two_sources'), findsOneWidget);
      await leave(tester);
    });

    testWidgets('finer ground is refused on a square of the server', (
      tester,
    ) async {
      final b = TerrainGrid.boundsOf(home);
      final rectangle = TerrainRectangle(
        TerrainRectangle.unitAt(b.south + 0.1, b.west + 0.1),
        TerrainRectangle.unitAt(b.south + 0.12, b.west + 0.12),
      );
      Future<TerrainRectangleNeeds> show({bool serverFirst = false}) async {
        final areas = (await tester.runAsync(phone.store.list))!;
        final needs = TerrainRectangleNeeds(rectangle, areas);
        await pumpScreen(
          tester,
          container,
          Scaffold(
            body: TerrainRectangleBar(
              rectangle: rectangle,
              drawing: false,
              needs: needs,
              serverComesFirst: serverFirst,
              onCancel: () {},
              onDrawAgain: () {},
              onDownload: () {},
            ),
          ),
        );
        return needs;
      }

      phone.addServerGround(inventedServerGround());
      expect((await show()).isOnOtherGround, isTrue);
      expect(text('terrain_fine_other_ground'), findsOneWidget);
      expect(text('terrain_download'), findsNothing);
      // Downloading the square alone would bring the server's again.
      await show(serverFirst: true);
      expect(text('terrain_fine_other_ground'), findsNothing);
      expect(
        find.textContaining('set “Where to get ground from” to Mapterhorn'),
        findsOneWidget,
      );

      // Downloaded from the open service since, that is what is drawn.
      await tester.runAsync(
        () async => phone.store.delete((await phone.store.list()).single.key),
      );
      phone.addGround();
      expect((await show()).isOnOtherGround, isFalse);
      expect(text('terrain_download'), findsOneWidget);
    });
  });

  group('a cave whose height is read in the next square', () {
    setUp(withServer);

    /// Its home square is on the phone, the next one not; [begin] taps the
    /// download there.
    Future<void> begin(WidgetTester tester) async {
      await tester.runAsync(() async {
        await phone.addCave();
        await phone.placeBySurvey(
          await phone.addModel('test_cave.lox'),
          altitudeM: null,
          longitude: (home.x + 1) * 180 / 512 - 180,
        );
        await phone.addEntrance(
          latitude: null,
          longitude: null,
          station: 'test_cave.main.4',
        );
      });
      await pumpScreen(
        tester,
        container,
        TerrainViewPage(
          title: 'Invented cave',
          caveUuid: phone.cave,
          model: phone.model,
        ),
      );
      final download = text('terrain_view_download');
      await until(tester, () => download.evaluate().isNotEmpty);
      await tester.tap(download);
      await settleWithRealTime(tester);
    }

    testWidgets('gets it from the open service when that is drawn', (
      tester,
    ) async {
      await wish(tester, GroundWish.silexgis);
      phone.addGround();
      await begin(tester);
      expect(find.byType(TerrainSourceDialog), findsNothing);
      await agree(tester);
      expect(phone.downloader.begun, [east]);
      expect(phone.serverDownloader.begun, isEmpty);
      await leave(tester);
    });

    testWidgets('gets both from one source when a server is drawn', (
      tester,
    ) async {
      await wish(tester, GroundWish.mapterhorn);
      phone.addServerGround(inventedServerGround());
      await begin(tester);
      await agree(tester);
      expect(
        container.read(terrainAreaDownloadsProvider).items.map((i) => i.cell),
        unorderedEquals([home, east]),
      );
      expect(phone.serverDownloader.begun, isEmpty);
      await leave(tester);
    });
  });

  testWidgets('finer ground that lacks its square gets that of the open '
      'service, whatever the setting', (tester) async {
    withServer();
    await wish(tester, GroundWish.silexgis);
    final b = TerrainGrid.boundsOf(home);
    final part = TerrainRectangle(
      TerrainRectangle.unitAt(b.south + 0.1, b.west + 0.1),
      TerrainRectangle.unitAt(b.south + 0.12, b.west + 0.12),
    ).parts.first;
    writeInventedPart(phone.areas, part);
    await openMap(tester);
    await tester.tap(text('terrain_fine_fetch_square'));
    await settleWithRealTime(tester);
    expect(find.byType(TerrainSourceDialog), findsNothing);
    await agree(tester);
    expect(phone.downloader.begun, [home]);
    expect(phone.serverDownloader.begun, isEmpty);
    await leave(tester);
  });

  testWidgets('a height the server has put right since holds for ground on the '
      'phone, in the view that is open and without a connection later', (
    tester,
  ) async {
    withServer();
    await tester.runAsync(() async {
      await phone.addCave();
      await phone.addModel('test_cave.lox');
      await phone.placeBySurvey(phone.model!);
      phone.addServerGround(inventedServerGround());
    });
    club.grounds = [InventedInstallation.ground(offset: 41.5)];
    final answer = Completer<void>();
    club.delay = answer.future;
    await pumpScreen(
      tester,
      container,
      TerrainViewPage(
        title: 'Invented cave',
        caveUuid: phone.cave,
        model: phone.model,
      ),
    );
    await until(tester, () => phone.view.pages.isNotEmpty, what: 'a view');
    final page = phone.view.page..say(const TerrainSceneReady());
    final first = page.all<OpenTerrain>().single.source;
    expect(first.heightOffsetM, 0);

    answer.complete();
    await until(tester, () => page.all<OpenTerrain>().length == 2);
    final second = page.all<OpenTerrain>().last.source;
    expect(second.heightOffsetM, 41.5);
    expect(second.setId, isNot(first.setId));
    expect(page.all<SetTerrainCave>(), hasLength(2));
    expect(phone.serverDownloader.begun, isEmpty);
    await leave(tester);

    club.reachable = false;
    container.invalidate(offeredGroundsProvider);
    await tester.runAsync(() async {
      // Read by a store that was told nothing, as after a restart.
      final later = TerrainAreaStore(() async => phone.areas);
      expect((await later.list()).single.info!.heightOffsetM, 41.5);
      later.dispose();
    });
  });

  for (final locale in ['en', 'ro']) {
    testWidgets('all of it fits every device, in $locale', (tester) async {
      withServer();
      await tester.runAsync(() => LocServ.inst.setLocale(locale));
      addTearDown(() => LocServ.inst.setLocale('en'));
      phone
        ..addGround()
        ..addServerGround(inventedServerGround(id: 'g-0'))
        ..addGround(east);
      phone.serverDownloader.tiles['g-1'] = {home};
      for (final profile in deviceProfiles) {
        LayoutHarness.applyProfile(tester, profile);
        await pumpScreen(tester, container, const TerrainAreasPage());
        await settleWithRealTime(tester, rounds: 3);
        expect(tester.takeException(), isNull, reason: profile.name);
        await leave(tester);
        await choose(tester, {home});
        expect(find.byType(TerrainDownloadDialog), findsOneWidget);
        expect(tester.takeException(), isNull, reason: profile.name);
        await leave(tester);
      }
    });
  }
}
