import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/providers/terrain_view_providers.dart';
import 'package:speleoloc/screens/cave_model/cave_model_viewer_page.dart';
import 'package:speleoloc/screens/terrain/terrain_controls_bar.dart';
import 'package:speleoloc/screens/terrain/terrain_correction_panel.dart';
import 'package:speleoloc/screens/terrain/terrain_layers_controller.dart';
import 'package:speleoloc/screens/terrain/terrain_layers_sheet.dart';
import 'package:speleoloc/screens/terrain/terrain_move_pad.dart';
import 'package:speleoloc/screens/terrain/terrain_squares_layer.dart';
import 'package:speleoloc/screens/terrain/terrain_view_page.dart';
import 'package:speleoloc/services/cave_geometry/cave_placement.dart';
import 'package:speleoloc/services/map/tile_layer_sources.dart';
import 'package:speleoloc/services/network/network_kind_probe.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/services/terrain_scene/online_map.dart';
import 'package:speleoloc/services/terrain_scene/own_map.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_command.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_event.dart';
import 'package:speleoloc/utils/app_routes.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/model_viewer/model_viewer_unavailable.dart';
import 'package:speleoloc/widgets/terrain_areas/terrain_download_dialog.dart';

import '../../support/device_profiles.dart';
import '../../support/fake_terrain_view.dart';
import '../../support/invented_mbtiles.dart';
import '../../support/layout_harness.dart';
import '../../support/protection_marks.dart';
import '../../support/pump_app.dart';
import '../../support/invented_terrain_area.dart';
import '../../support/terrain_view_fixture.dart';
import '../../support/toast_host.dart';

const _drawn = TerrainCaveDrawn(cave: 'c1', walls: TerrainWallsState.drawn);

/// The screen around the 3D terrain, with the view replaced by a stand-in.
/// Every cave and place is invented.
String _groundNote(String source) =>
    LocServ.inst.t('terrain_view_ground_source', {'source': source});

void main() {
  useLayoutHarness();

  late TerrainViewFixture phone;

  void use(TerrainViewFixture fixture) {
    phone = fixture;
    addTearDown(() async {
      await phone.dispose();
    });
  }

  String t(String key, [Map<String, String>? params]) =>
      LocServ.inst.t(key, params);

  FakeTerrainPage page() => phone.view.page;

  Future<void> show(
    WidgetTester tester, {
    WorldPoint? spot,
    Map<String, WidgetBuilder> routes = const {},
  }) => pumpScreenWithToasts(
    tester,
    phone.container,
    TerrainViewPage(
      title: 'Invented cave',
      caveUuid: phone.cave,
      model: phone.model,
      spot: spot,
    ),
    routes: routes,
  );

  /// Opens the page up to a drawn cave.
  Future<void> showDrawn(WidgetTester tester) async {
    await show(tester);
    await until(tester, () => phone.view.pages.isNotEmpty, what: 'a view');
    page()
      ..say(const TerrainSceneReady())
      ..say(const TerrainGroundDrawn())
      ..say(_drawn);
    await tester.pump();
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    await drainToasts(tester);
  }

  testWidgets('tells the page the whole scene, the ground first', (
    tester,
  ) async {
    use(TerrainViewFixture());
    await tester.runAsync(phone.complete);
    await show(tester);
    await until(tester, () => phone.view.pages.isNotEmpty);
    expect(page().sent, isEmpty, reason: 'the page is not ready yet');
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    page().say(const TerrainSceneReady());
    expect(page().sent.first, isA<OpenTerrain>());
    final open = page().sent.first as OpenTerrain;
    expect(open.lookAt!.south, lessThan(TerrainViewFixture.latitude));
    expect(open.lookAt!.north, greaterThan(TerrainViewFixture.latitude));
    final cave = page().all<SetTerrainCave>().single.cave!;
    expect(cave.standsOnGround, isTrue);
    expect(cave.placement.longitude, TerrainViewFixture.longitude);
    expect(cave.placement.altitudeM, 0);
    expect(page().all<SetTerrainEntrances>().single.entrances, hasLength(1));
    expect(page().sent.last, isA<FlyToTerrain>());
    expect((page().sent.last as FlyToTerrain).target, isA<WholeCave>());

    page()
      ..say(const TerrainGroundDrawn())
      ..say(_drawn);
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text(t('terrain_view_approximate')), findsOneWidget);

    // Opened anew by the system: all of it again.
    page().sent.clear();
    page().say(const TerrainSceneReady());
    expect(page().sent.first, isA<OpenTerrain>());
    expect(page().all<SetTerrainCave>(), hasLength(1));
    await leave(tester);
  });

  testWidgets('the controls tell the page what to show', (tester) async {
    use(TerrainViewFixture());
    await tester.runAsync(phone.complete);
    await showDrawn(tester);
    Future<TerrainSceneCommand> press(String key) async {
      page().sent.clear();
      await tester.tap(find.text(t(key)));
      await tester.pump();
      return page().sent.single;
    }

    expect(
      (await press('terrain_view_cut') as SetTerrainSurface).mode,
      TerrainSurfaceMode.cutaway,
    );
    page().say(
      const TerrainSurfaceChanged(
        cutawayAvailable: true,
        isCutAway: false,
        pausedBy: CutawayPause.angle,
      ),
    );
    await tester.pump();
    expect(find.text(t('terrain_view_cut_angle')), findsOneWidget);
    expect(
      (await press('terrain_view_cut') as SetTerrainSurface).mode,
      TerrainSurfaceMode.overlay,
    );
    expect(find.text(t('terrain_view_cut_angle')), findsNothing);

    final walls = await press('terrain_view_walls') as SetTerrainCaveParts;
    expect((walls.walls, walls.line), (false, true));
    final line = await press('terrain_view_line') as SetTerrainCaveParts;
    expect((line.walls, line.line), (false, false));
    expect(
      (await press('terrain_view_north') as FlyToTerrain).target,
      isA<NorthUp>(),
    );
    expect(
      (await press('terrain_view_whole_cave') as FlyToTerrain).target,
      isA<WholeCave>(),
    );
    page().say(TerrainEntranceTapped('${page().hashCode}'));
    await tester.tap(find.byIcon(Icons.copyright));
    await tester.pumpAndSettle();
    expect(find.textContaining('Invented survey, Nobody'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('says which model is drawn when the cave has several', (
    tester,
  ) async {
    use(TerrainViewFixture());
    late DocumentationFile drawn;
    await tester.runAsync(() async {
      await phone.addCave();
      await phone.addModel('test_surface.lox', present: false);
      drawn = await phone.addModel('test_cave.lox');
      await phone.addEntrance();
      phone.addGround();
      // Opened for the cave, not for one of them.
      phone.model = null;
    });
    await showDrawn(tester);
    final which = t('terrain_view_which_model', {'title': drawn.title});
    expect(find.text(which), findsOneWidget);
    await leave(tester);

    phone.model = drawn;
    phone.view.pages.clear();
    await showDrawn(tester);
    expect(find.text(which), findsNothing, reason: 'the caver chose it');
    await leave(tester);
  });

  testWidgets('a tapped entrance says its name', (tester) async {
    use(TerrainViewFixture());
    await tester.runAsync(phone.complete);
    await showDrawn(tester);
    final id = page().all<SetTerrainEntrances>().single.entrances.single.id;
    page().say(TerrainEntranceTapped(id));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Upper entrance'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('says so where the platform cannot show the view', (
    tester,
  ) async {
    use(TerrainViewFixture());
    await tester.runAsync(phone.complete);
    final desktop = ProviderContainer(
      parent: phone.container,
      overrides: [terrainViewBuilderProvider.overrideWithValue(null)],
    );
    addTearDown(desktop.dispose);
    await pumpScreen(tester, desktop, TerrainViewPage(caveUuid: phone.cave));
    expect(find.byType(ModelViewerUnavailable), findsOneWidget);
    expect(find.byType(TerrainControlsBar), findsNothing);
    expect(phone.view.pages, isEmpty);
    await leave(tester);
  });

  group('ground', () {
    testWidgets('that is missing is offered, fetched and then drawn', (
      tester,
    ) async {
      use(TerrainViewFixture());
      await tester.runAsync(() async {
        await phone.addCave();
        await phone.addModel('test_cave.lox');
        await phone.addEntrance();
      });
      await show(tester);
      await until(
        tester,
        () =>
            find.text(t('terrain_view_no_ground_title')).evaluate().isNotEmpty,
      );
      expect(phone.view.pages, isEmpty);

      await tester.tap(find.text(t('terrain_view_download')));
      await settle(tester);
      expect(find.byType(TerrainDownloadDialog), findsOneWidget);
      await tester.tap(find.text(t('terrain_download')));
      await until(tester, () => phone.downloader.begun.isNotEmpty);
      expect(phone.downloader.begun, [TerrainViewFixture.home]);
      phone.downloader.progress(1, 2);
      await tester.pump();
      // Its own card says how far it is, and nothing offers it again.
      expect(find.text(t('terrain_view_download')), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsWidgets);

      phone.addGround();
      await tester.runAsync(phone.announceGround);
      phone.downloader.finish();
      await until(tester, () => phone.view.pages.isNotEmpty);
      await settle(tester);
      expect(find.text(t('terrain_download_done')), findsNothing);
      await leave(tester);
    });

    testWidgets('that arrives while the view is open is taken up by it', (
      tester,
    ) async {
      use(TerrainViewFixture());
      await tester.runAsync(phone.complete);
      await showDrawn(tester);
      final before = page().all<OpenTerrain>().single.source;
      Future<Object?>? oldPicture;
      page().onSend = (command) {
        if (command is OpenTerrain) {
          oldPicture = before.picture(const SourceTileId(0, 0, 0));
        }
      };

      phone.addGround(TerrainViewFixture.neighbour);
      await tester.runAsync(phone.announceGround);
      await until(tester, () => page().all<OpenTerrain>().length == 2);
      final now = page().all<OpenTerrain>().last;
      expect(now.lookAt, isNull, reason: 'the camera stays');
      expect(now.source.setId, isNot(before.setId));
      expect(now.source.areas, hasLength(2));
      await settle(tester);
      expect(phone.view.pages, hasLength(1));
      await tester.runAsync(() async {
        expect(
          await oldPicture,
          isNotNull,
          reason: 'the page still asks the old ground until told of the new',
        );
        expect(await now.source.groundAvailable(), isNotEmpty);
        await expectLater(before.groundAvailable(), throwsA(anything));
      });

      await leave(tester);
      await tester.runAsync(
        () async =>
            expectLater(now.source.groundAvailable(), throwsA(anything)),
      );
    });

    testWidgets('that is deleted takes the view down', (tester) async {
      use(TerrainViewFixture());
      await tester.runAsync(phone.complete);
      await showDrawn(tester);
      await tester.runAsync(phone.removeGround);
      await until(tester, () => phone.view.shown == 0);
      expect(find.text(t('terrain_view_no_ground_title')), findsOneWidget);
      await leave(tester);
    });

    testWidgets('of the cave\'s own square alone is offered, and the map of '
        'squares is one press away', (tester) async {
      use(TerrainViewFixture());
      await tester.runAsync(() async {
        await phone.addCave();
        await phone.addModel('test_cave.lox');
        // About a kilometre west of the next square.
        await phone.addEntrance(
          longitude: (TerrainViewFixture.home.x + 1) * 180 / 512 - 180 - 0.013,
        );
      });
      await show(tester);
      await until(
        tester,
        () => find.text(t('terrain_view_download')).evaluate().isNotEmpty,
      );
      await tester.tap(find.text(t('terrain_view_download')));
      await settle(tester);
      await tester.tap(find.text(t('terrain_download')));
      await until(tester, () => phone.downloader.begun.isNotEmpty);
      phone.downloader.finish();
      await settle(tester);
      expect(phone.downloader.begun, [TerrainViewFixture.home]);

      Future<void> openAndCloseMap(Finder button) async {
        await tester.ensureVisible(button);
        await tester.tap(button);
        await until(
          tester,
          () => find.byType(TerrainSquaresLayer).evaluate().isNotEmpty,
        );
        Navigator.of(tester.element(find.byType(TerrainSquaresLayer))).pop();
        await settle(tester);
      }

      await openAndCloseMap(find.text(t('terrain_areas_choose')));
      phone.addGround();
      await tester.runAsync(phone.announceGround);
      await until(tester, () => phone.view.pages.isNotEmpty);
      await openAndCloseMap(find.byTooltip(t('terrain_picker_title')));
      expect(phone.view.shown, 1);
      expect(phone.view.pages, hasLength(1));
      await leave(tester);
    });
  });

  group('a cave that cannot be placed is told about over the ground:', () {
    final cases = <String, Future<void> Function()>{
      'terrain_view_no_model': () async {
        await phone.addEntrance(station: null);
      },
      'terrain_view_file_missing': () async {
        await phone.addModel('test_cave.lox', present: false);
        await phone.addEntrance();
      },
      'terrain_view_file_damaged': () async {
        await phone.addModel('test_cave.lox', content: 'no survey at all');
        await phone.addEntrance();
      },
      'terrain_view_file_too_large': () async {
        final model = await phone.addModel('test_cave.lox');
        // Holds nothing, and takes no space on the disk either.
        File(
            p.join(phone.documents.path, model.fileName),
          ).openSync(mode: FileMode.append)
          ..truncateSync(200 << 20)
          ..closeSync();
        await phone.addEntrance();
      },
      'terrain_view_no_entrance': () => phone.addModel('test_cave.lox'),
      'terrain_view_no_coordinates': () async {
        await phone.addModel('test_cave.lox');
        await phone.addEntrance(latitude: null, longitude: null);
      },
      'terrain_view_not_mapped': () async {
        await phone.addModel('test_cave.lox');
        await phone.addEntrance(station: null);
      },
      'terrain_view_station_missing': () async {
        await phone.addModel('test_cave.lox');
        await phone.addEntrance(station: 'of.another.version');
      },
    };
    for (final MapEntry(key: text, value: arrange) in cases.entries) {
      testWidgets(text, (tester) async {
        use(TerrainViewFixture());
        await tester.runAsync(() async {
          await phone.addCave();
          phone.model = null;
          await arrange();
          phone.addGround();
        });
        await show(
          tester,
          spot: const WorldPoint(
            longitude: TerrainViewFixture.longitude,
            latitude: TerrainViewFixture.latitude,
          ),
        );
        await until(tester, () => phone.view.pages.isNotEmpty);
        page()
          ..say(const TerrainSceneReady())
          ..say(const TerrainGroundDrawn());
        await tester.pump();
        expect(find.text(t(text)), findsOneWidget);
        expect(page().all<SetTerrainCave>(), isEmpty);
        expect(page().all<FlyToTerrain>().single.target, isA<TerrainPlace>());
        expect(find.text(t('terrain_view_cut')), findsNothing);
        expect(find.text(t('terrain_view_approximate')), findsNothing);
        await leave(tester);
      });
    }
  });

  testWidgets('a note put away still leads to what puts it right', (
    tester,
  ) async {
    use(TerrainViewFixture());
    late Uuid entrance;
    await tester.runAsync(() async {
      await phone.addCave();
      await phone.addModel('test_cave.lox');
      entrance = await phone.addEntrance(latitude: null, longitude: null);
      phone.addGround();
    });
    Object? opened;
    await show(
      tester,
      spot: const WorldPoint(
        longitude: TerrainViewFixture.longitude,
        latitude: TerrainViewFixture.latitude,
      ),
      routes: {
        cavePlaceRoute: (context) {
          opened = ModalRoute.of(context)!.settings.arguments;
          return const Scaffold(body: Text('the entrance'));
        },
      },
    );
    await until(tester, () => phone.view.pages.isNotEmpty);
    page()
      ..say(const TerrainSceneReady())
      ..say(const TerrainGroundDrawn());
    await tester.pump();
    await tester.tap(find.byTooltip(t('close')));
    await tester.pump();
    expect(find.text(t('terrain_view_no_coordinates')), findsNothing);
    await tester.tap(find.text(t('terrain_view_fix_entrance')));
    await settle(tester);
    expect((opened! as CavePlaceRouteArgs).cavePlaceUuid, entrance);
    await leave(tester);
  });

  testWidgets('a station the file lacks leads to where one is chosen', (
    tester,
  ) async {
    use(TerrainViewFixture());
    late Uuid entrance;
    await tester.runAsync(() async {
      await phone.addCave();
      await phone.addModel('test_cave.lox');
      entrance = await phone.addEntrance(station: 'of.another.version');
      phone.addGround();
    });
    await show(tester);
    await until(tester, () => phone.view.pages.isNotEmpty);
    page()
      ..say(const TerrainSceneReady())
      ..say(const TerrainGroundDrawn());
    await tester.pump();
    await tester.tap(find.text(t('terrain_view_fix_station')));
    await until(
      tester,
      () => find.byType(CaveModelViewerPage).evaluate().isNotEmpty,
    );
    final opened = tester.widget<CaveModelViewerPage>(
      find.byType(CaveModelViewerPage),
    );
    expect(opened.focusPlaceUuid, entrance);
    expect(opened.choosesStation, isTrue);
    await leave(tester);
  });

  testWidgets('a cave without any coordinates says so instead of the view', (
    tester,
  ) async {
    use(TerrainViewFixture());
    late Uuid entrance;
    await tester.runAsync(() async {
      await phone.addCave();
      await phone.addModel('test_cave.lox');
      entrance = await phone.addEntrance(latitude: null, longitude: null);
      phone.addGround();
    });
    await show(
      tester,
      routes: {
        // As if the caver had entered them there.
        cavePlaceRoute: (_) => const Scaffold(body: Text('the entrance')),
      },
    );
    await until(
      tester,
      () => find.text(t('terrain_view_no_place_title')).evaluate().isNotEmpty,
    );
    await tester.tap(find.text(t('terrain_view_fix_entrance')));
    await settle(tester);
    expect(find.text('the entrance'), findsOneWidget);
    await tester.runAsync(
      () =>
          (phone.db.update(
            phone.db.cavePlaces,
          )..where((row) => row.uuid.equalsValue(entrance))).write(
            const CavePlacesCompanion(
              latitude: Value(TerrainViewFixture.latitude),
              longitude: Value(TerrainViewFixture.longitude),
            ),
          ),
    );
    Navigator.of(tester.element(find.text('the entrance'))).pop();
    await until(tester, () => phone.view.pages.isNotEmpty);
    await leave(tester);
  });

  group('walls', () {
    testWidgets('the file does not have', (tester) async {
      use(TerrainViewFixture());
      await tester.runAsync(() async {
        await phone.addCave();
        await phone.addModel('test_cave.3d');
        await phone.addEntrance();
        phone.addGround();
      });
      await showDrawn(tester);
      expect(find.text(t('terrain_view_no_walls')), findsOneWidget);
      expect(find.text(t('terrain_view_walls')), findsNothing);
      await tester.tap(find.byTooltip(t('close')));
      await tester.pump();
      expect(find.text(t('terrain_view_no_walls')), findsNothing);
      await leave(tester);
    });

    testWidgets('that are too many', (tester) async {
      use(TerrainViewFixture(maxWallTriangles: 1));
      await tester.runAsync(phone.complete);
      await showDrawn(tester);
      expect(find.text(t('terrain_view_walls_too_many')), findsOneWidget);
      await leave(tester);
    });

    testWidgets('that did not load', (tester) async {
      use(TerrainViewFixture());
      await tester.runAsync(phone.complete);
      await showDrawn(tester);
      page().say(
        const TerrainCaveDrawn(cave: 'c1', walls: TerrainWallsState.failed),
      );
      await tester.pump();
      expect(find.text(t('terrain_view_walls_failed')), findsOneWidget);
      await leave(tester);
    });
  });

  group('when the view fails', () {
    const texts = {
      TerrainSceneFailure.page: 'terrain_view_failed_page',
      TerrainSceneFailure.tooOld: 'terrain_view_failed_too_old',
      TerrainSceneFailure.graphicsUnsupported:
          'terrain_view_failed_unsupported',
      TerrainSceneFailure.graphicsLost: 'terrain_view_failed_graphics',
      TerrainSceneFailure.drawing: 'terrain_view_failed_drawing',
      TerrainSceneFailure.ground: 'terrain_view_failed_ground',
      TerrainSceneFailure.renderer: 'terrain_view_failed_renderer',
    };
    for (final MapEntry(key: failure, value: text) in texts.entries) {
      testWidgets('${failure.name} is explained', (tester) async {
        use(TerrainViewFixture());
        await tester.runAsync(phone.complete);
        await showDrawn(tester);
        page().say(TerrainSceneFailed(failure));
        await tester.pump();
        expect(find.text(t(text)), findsOneWidget);
        expect(phone.view.shown, 0);

        if (failure == TerrainSceneFailure.tooOld) {
          expect(find.text(t('retry')), findsNothing);
        } else {
          await tester.tap(find.text(t('retry')));
          await until(tester, () => phone.view.pages.length == 2);
          page().say(const TerrainSceneReady());
          expect(page().sent.first, isA<OpenTerrain>());
          expect(phone.view.shown, 1);
        }
        await leave(tester);
      });
    }

    testWidgets('on the cave alone, the ground stays', (tester) async {
      use(TerrainViewFixture());
      await tester.runAsync(phone.complete);
      await showDrawn(tester);
      page().say(const TerrainSceneFailed(TerrainSceneFailure.cave));
      await tester.pump();
      expect(find.text(t('terrain_view_cave_failed')), findsOneWidget);
      expect(find.text(t('terrain_view_adjust')), findsNothing);
      expect(phone.view.shown, 1);
      await leave(tester);
    });

    testWidgets('no height of the ground there: said, until the cave is drawn '
        'after all', (tester) async {
      use(TerrainViewFixture());
      await tester.runAsync(phone.complete);
      await show(tester);
      await until(tester, () => phone.view.pages.isNotEmpty);
      page()
        ..say(const TerrainSceneReady())
        ..say(const TerrainGroundDrawn())
        ..say(const TerrainCaveWaits('c1'))
        ..say(const TerrainCaveWaits('c1'));
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text(t('terrain_view_cave_waits')), findsOneWidget);
      // Nothing is said of a cave that is not to be seen.
      expect(find.text(t('terrain_view_approximate')), findsNothing);
      expect(find.text(t('terrain_view_adjust')), findsNothing);
      final flights = page().all<FlyToTerrain>().map((f) => f.target);
      expect(flights.map((to) => to.runtimeType), [WholeCave, TerrainPlace]);
      final place = flights.last as TerrainPlace;
      expect(place.longitude, TerrainViewFixture.longitude);
      expect(place.latitude, TerrainViewFixture.latitude);

      page().say(_drawn);
      await tester.pump();
      expect(find.text(t('terrain_view_cave_waits')), findsNothing);
      expect(find.text(t('terrain_view_approximate')), findsOneWidget);
      await leave(tester);
    });

    testWidgets('graphics lost once are drawn again', (tester) async {
      use(TerrainViewFixture());
      await tester.runAsync(phone.complete);
      await showDrawn(tester);
      page().say(const TerrainGraphicsLost());
      await tester.pump();
      expect(find.text(t('terrain_view_graphics_lost')), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      page().say(const TerrainGraphicsRecovered());
      await tester.pump();
      expect(find.text(t('terrain_view_graphics_lost')), findsNothing);
      await leave(tester);
    });

    testWidgets('a page that never comes up is given up', (tester) async {
      use(TerrainViewFixture(pageTimeout: const Duration(seconds: 30)));
      await tester.runAsync(phone.complete);
      await show(tester);
      await until(tester, () => phone.view.pages.isNotEmpty);
      await tester.pump(const Duration(seconds: 31));
      expect(find.text(t('terrain_view_failed_page')), findsOneWidget);
      await leave(tester);
    });

    testWidgets('so is one opened anew after the app was away', (tester) async {
      use(TerrainViewFixture(pageTimeout: const Duration(seconds: 30)));
      await tester.runAsync(phone.complete);
      await showDrawn(tester);
      await tester.pump(const Duration(seconds: 31));
      expect(phone.view.shown, 1);
      page().say(const TerrainPageReopened());
      await tester.pump(const Duration(seconds: 29));
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      page().say(const TerrainSceneReady());
      await tester.pump(const Duration(seconds: 31));
      expect(phone.view.shown, 1, reason: 'it came up in time');

      page().say(const TerrainPageReopened());
      await tester.pump(const Duration(seconds: 31));
      expect(find.text(t('terrain_view_failed_page')), findsOneWidget);
      await leave(tester);
    });
  });

  group('a cave placed by its survey', () {
    Future<void> arrange(
      WidgetTester tester, {
      double? altitudeM = 800,
      double turnDeg = 0,
    }) async {
      use(TerrainViewFixture());
      await tester.runAsync(() async {
        await phone.complete();
        await phone.placeBySurvey(
          phone.model!,
          altitudeM: altitudeM,
          turnDeg: turnDeg,
        );
      });
      await showDrawn(tester);
    }

    testWidgets('stands at its altitude, says nothing of being approximate '
        'and is not moved by hand', (tester) async {
      await arrange(tester, turnDeg: 30);
      final cave = page().all<SetTerrainCave>().single.cave!;
      expect(cave.standsOnGround, isFalse);
      expect(cave.placement.altitudeM, 800);
      expect(cave.placement.turnDegrees, -30);
      expect(cave.placement.horizontalScale, 1.0003);
      expect(find.text(t('terrain_view_approximate')), findsNothing);
      expect(find.text(t('terrain_view_height_estimated')), findsNothing);
      expect(find.text(t('terrain_view_adjust')), findsNothing);
      expect(find.text(t('terrain_view_walls')), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(page().all<SetTerrainEntrances>().single.entrances, hasLength(1));
      await leave(tester);
    });

    testWidgets('is drawn anew when ground that counts its heights from '
        'elsewhere takes the place of the other', (tester) async {
      await arrange(tester);
      expect(find.text(_groundNote('Mapterhorn')), findsNothing);
      phone.addServerGround(inventedServerGround(heightOffsetM: 41.5));
      await tester.runAsync(phone.announceGround);
      await until(tester, () => page().all<OpenTerrain>().length == 2);
      await settle(tester);
      // The one downloaded last, alone.
      final source = page().all<OpenTerrain>().last.source;
      expect(source.heightOffsetM, 41.5);
      expect(source.areas, hasLength(1));
      expect(page().all<SetTerrainCave>(), hasLength(2));
      expect(find.text(_groundNote('Clubul Speo Example')), findsOneWidget);
      await leave(tester);
    });

    testWidgets('without a height stands with its entrance on the ground, and '
        'says so', (tester) async {
      await arrange(tester, altitudeM: null, turnDeg: 30);
      final cave = page().all<SetTerrainCave>().single.cave!;
      expect(cave.standsOnGround, isTrue);
      // The survey still says where: only the heights are moved.
      expect(cave.placement.longitude, TerrainViewFixture.longitude);
      expect(cave.placement.turnDegrees, -30);
      final entrance = cave.geometry.centreline
          .stationNamed('test_cave.main.1')!
          .position;
      expect(cave.footPoint, entrance);
      expect(cave.placement.toWorld(entrance).altitudeM, closeTo(0, 1e-9));
      expect(cave.placement.filePoint, isNot(entrance));

      expect(find.text(t('terrain_view_approximate')), findsNothing);
      expect(find.text(t('terrain_view_adjust')), findsNothing);
      await tester.tap(find.text(t('terrain_view_height_estimated')));
      await tester.pumpAndSettle();
      expect(
        find.text(
          t('terrain_view_height_estimated_text', {
            'entrance': 'Upper entrance',
          }),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text(t('close')));
      await tester.pumpAndSettle();
      await leave(tester);
    });
  });

  for (final (others, key, params) in const [
    (
      <String>[],
      'terrain_view_apart_one',
      {'entrance': 'Upper entrance', 'distance': '1.10 km'},
    ),
    // Others that fit: it is about that entrance.
    (
      ['Middle', 'Lower'],
      'terrain_view_apart_some',
      {'entrances': 'Upper entrance (1.10 km)'},
    ),
  ]) {
    testWidgets('coordinates far from where the survey has the entrance are '
        'told, and the cave stands by the survey: $key', (tester) async {
      use(TerrainViewFixture());
      await tester.runAsync(() async {
        await phone.addCave();
        await phone.placeBySurvey(await phone.addModel('test_cave.lox'));
        await phone.addEntrance(latitude: TerrainViewFixture.latitude + 0.01);
        for (final title in others) {
          await phone.addEntrance(title: title, isMain: false);
        }
        phone.addGround();
      });
      await showDrawn(tester);
      final cave = page().all<SetTerrainCave>().single.cave!;
      expect(cave.placement.latitude, TerrainViewFixture.latitude);
      expect(find.text(t(key, params)), findsOneWidget);
      await leave(tester);
    });
  }

  testWidgets('two servers that put the cave at two places are told', (
    tester,
  ) async {
    use(TerrainViewFixture());
    await tester.runAsync(() async {
      await phone.complete();
      await phone.placeBySurvey(phone.model!, profile: 'invented-1');
      await phone.placeBySurvey(
        phone.model!,
        profile: 'invented-2',
        latitude: TerrainViewFixture.latitude + 0.00001,
      );
    });
    await showDrawn(tester);
    expect(
      find.text(
        t('terrain_view_servers_apart', {'distance': '1.1 m', 'server': '?'}),
      ),
      findsOneWidget,
    );
    await leave(tester);
  });

  group('a surveyed cave without a height', () {
    Future<void> arrange(
      WidgetTester tester,
      Future<void> Function() entrances,
    ) async {
      use(TerrainViewFixture());
      await tester.runAsync(() async {
        await phone.addCave();
        await phone.placeBySurvey(
          await phone.addModel('test_cave.lox'),
          altitudeM: null,
        );
        await entrances();
        phone.addGround();
      });
      await showDrawn(tester);
      await tester.tap(find.text(t('terrain_view_height_estimated')));
      await tester.pumpAndSettle();
    }

    testWidgets('needs no coordinates of the entrance it stands by', (
      tester,
    ) async {
      await arrange(
        tester,
        () => phone.addEntrance(latitude: null, longitude: null),
      );
      expect(find.text(t('terrain_view_no_coordinates')), findsNothing);
      expect(page().all<SetTerrainCave>().single.cave!.standsOnGround, isTrue);
      expect(find.textContaining('“Upper entrance”'), findsOneWidget);
      expect(find.text(t('terrain_view_fix_station')), findsNothing);
      await leave(tester);
    });

    testWidgets('stands by a station of the survey when no entrance is '
        'mapped, and leads to where one is', (tester) async {
      await arrange(tester, () => phone.addEntrance(station: null));
      expect(find.text(t('terrain_view_not_mapped')), findsNothing);
      final cave = page().all<SetTerrainCave>().single.cave!;
      expect(
        cave.footPoint,
        cave.geometry.centreline.stationNamed('test_cave.main.0')!.position,
      );
      expect(
        find.text(
          t('terrain_view_height_marked_text', {'station': 'test_cave.main.0'}),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text(t('terrain_view_fix_station')));
      await until(
        tester,
        () => find.byType(CaveModelViewerPage).evaluate().isNotEmpty,
      );
      final viewer = tester.widget<CaveModelViewerPage>(
        find.byType(CaveModelViewerPage),
      );
      expect(viewer.choosesStation, isTrue);
      expect(phone.view.shown, 0);
      await leave(tester);
    });

    testWidgets('needs the ground its height is read from, though that is '
        'in the next square', (tester) async {
      use(TerrainViewFixture());
      // The middle of the cave is just west of the numbers' point, the mapped
      // station some metres east of it.
      final edge = (TerrainViewFixture.home.x + 1) * 180 / 512 - 180;
      await tester.runAsync(() async {
        await phone.addCave();
        await phone.placeBySurvey(
          await phone.addModel('test_cave.lox'),
          altitudeM: null,
          longitude: edge,
        );
        await phone.addEntrance(
          latitude: null,
          longitude: null,
          station: 'test_cave.main.4',
        );
        phone.addGround();
      });
      await show(tester);
      final text = find.text(
        t('terrain_view_no_ground_height', {'point': 'Upper entrance'}),
      );
      await until(tester, () => text.evaluate().isNotEmpty);
      expect(phone.view.pages, isEmpty);
      await tester.tap(find.text(t('terrain_view_download')));
      await settle(tester);
      await tester.tap(find.text(t('terrain_download')));
      await until(tester, () => phone.downloader.begun.isNotEmpty);
      expect(phone.downloader.begun, [TerrainViewFixture.neighbour]);

      phone.addGround(TerrainViewFixture.neighbour);
      await tester.runAsync(phone.announceGround);
      phone.downloader.finish();
      await until(tester, () => phone.view.pages.isNotEmpty);
      await settle(tester);
      await leave(tester);
    });

    testWidgets('is placed with no entrance at all', (tester) async {
      await arrange(tester, () async {});
      expect(find.text(t('terrain_view_no_entrance')), findsNothing);
      expect(find.text(t('terrain_view_fix_places')), findsOneWidget);
      await tester.tap(find.text(t('close')));
      await tester.pumpAndSettle();
      await leave(tester);
    });
  });

  group('placing by hand', () {
    Future<void> openPanel(WidgetTester tester) async {
      await tester.tap(find.text(t('terrain_view_adjust')).last);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(TerrainCorrectionPanel), findsOneWidget);
      page().sent.clear();
    }

    Future<List<CaveModelPlacementData>> rows(WidgetTester tester) async =>
        (await tester.runAsync(
          () => phone.db.select(phone.db.caveModelPlacement).get(),
        ))!;

    testWidgets('follows the finger, and is kept when saved', (tester) async {
      use(TerrainViewFixture());
      await tester.runAsync(phone.complete);
      await showDrawn(tester);
      await openPanel(tester);

      await tester.drag(find.byType(TerrainMovePad), const Offset(40, -20));
      await tester.pump();
      final moved = page().all<SetTerrainCorrection>().last.by;
      expect(moved.shiftEast, greaterThan(5));
      expect(moved.shiftNorth, greaterThan(2));
      expect(page().all<SetTerrainCave>(), isEmpty, reason: 'only moved');

      await tester.tap(find.byTooltip(t('terrain_adjust_up')));
      expect(page().all<SetTerrainCorrection>().last.by.shiftUp, 0.5);
      await tester.tap(find.byTooltip(t('terrain_adjust_turn_right')));
      await tester.pump();
      // Turned walls have to be loaded: the cave is given anew, moved.
      final again = page().all<SetTerrainCave>().single.cave!.placement;
      expect(again.turnDegrees, 1);
      expect(again.altitudeM, 0.5);
      // Nothing is moved until that one has arrived.
      final steps = page().all<SetTerrainCorrection>().length;
      await tester.tap(find.byTooltip(t('terrain_adjust_down')));
      expect(page().all<SetTerrainCorrection>(), hasLength(steps));
      page().say(_drawn);
      expect(page().all<SetTerrainCorrection>().last.by.shiftUp, -0.5);
      expect(page().all<SetTerrainCorrection>().last.by.shiftEast, 0);

      await tester.tap(find.text(t('save')));
      await until(
        tester,
        () => find.byType(TerrainCorrectionPanel).evaluate().isEmpty,
      );
      final row = (await rows(tester)).single;
      expect(row.turnDegrees, 1);
      expect(row.shiftEast, closeTo(moved.shiftEast, 1e-9));
      expect(row.shiftUp, 0);
      expect(page().all<SetTerrainCave>(), hasLength(1));
      await leave(tester);
    });

    testWidgets('the slider turns the line at once, the walls at the end', (
      tester,
    ) async {
      use(TerrainViewFixture());
      await tester.runAsync(phone.complete);
      await showDrawn(tester);
      await openPanel(tester);
      final finger = await tester.startGesture(
        tester.getCenter(find.byType(Slider)),
      );
      await finger.moveBy(const Offset(60, 0));
      await tester.pump();
      expect(
        page().all<SetTerrainCorrection>().last.by.turnDegrees,
        greaterThan(5),
      );
      expect(page().all<SetTerrainCave>(), isEmpty);
      await finger.up();
      await tester.pump();
      expect(page().all<SetTerrainCave>(), hasLength(1));
      await leave(tester);
    });

    testWidgets('is given up by cancel and by going back', (tester) async {
      use(TerrainViewFixture());
      await tester.runAsync(phone.complete);
      await showDrawn(tester);
      for (final giveUp in [
        () => tester.tap(find.text(t('cancel'))),
        () => tester.binding.handlePopRoute(),
      ]) {
        await openPanel(tester);
        await tester.tap(find.byTooltip(t('terrain_adjust_east')));
        await giveUp();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(TerrainCorrectionPanel), findsNothing);
        expect(find.byType(TerrainViewPage), findsOneWidget);
        expect(
          page().all<SetTerrainCave>().last.cave!.placement.longitude,
          TerrainViewFixture.longitude,
        );
        page().say(_drawn);
        await tester.pump();
      }
      expect(await rows(tester), isEmpty);
      await leave(tester);
    });

    for (final failure in [
      TerrainSceneFailure.renderer,
      TerrainSceneFailure.cave,
    ]) {
      testWidgets('ends when the view fails with ${failure.name}', (
        tester,
      ) async {
        use(TerrainViewFixture());
        await tester.runAsync(phone.complete);
        await showDrawn(tester);
        await openPanel(tester);
        await tester.tap(find.byTooltip(t('terrain_adjust_east')));
        page().say(TerrainSceneFailed(failure));
        await tester.pump();
        expect(find.byType(TerrainCorrectionPanel), findsNothing);
        expect(
          tester
              .widgetList(find.byWidgetPredicate((w) => w is PopScope))
              .every((scope) => (scope as PopScope).canPop),
          isTrue,
          reason: 'back leaves the screen',
        );

        if (failure == TerrainSceneFailure.renderer) {
          await tester.tap(find.text(t('retry')));
          await until(tester, () => phone.view.pages.length == 2);
          page().say(const TerrainSceneReady());
          await tester.pump();
          expect(find.byType(TerrainCorrectionPanel), findsNothing);
          expect(
            page().all<SetTerrainCave>().single.cave!.placement.longitude,
            TerrainViewFixture.longitude,
          );
        }
        await leave(tester);
      });
    }

    testWidgets('another entrance can be chosen', (tester) async {
      use(TerrainViewFixture());
      late Uuid lower;
      await tester.runAsync(() async {
        await phone.complete();
        lower = await phone.addEntrance(
          title: 'Lower entrance',
          latitude: TerrainViewFixture.latitude - 0.001,
          isMain: false,
          station: 'test_cave.main.3',
        );
      });
      await showDrawn(tester);
      await openPanel(tester);
      await tester.tap(find.text('Upper entrance'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Lower entrance').last);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        page().all<SetTerrainCave>().single.cave!.placement.latitude,
        TerrainViewFixture.latitude - 0.001,
      );
      await tester.tap(find.text(t('save')));
      await until(
        tester,
        () => find.byType(TerrainCorrectionPanel).evaluate().isEmpty,
      );
      expect((await rows(tester)).single.cavePlaceUuid, lower);
      await leave(tester);
    });

    testWidgets('an entrance only tried out does not change which ground is '
        'needed', (tester) async {
      use(TerrainViewFixture());
      await tester.runAsync(() async {
        await phone.complete();
        await phone.addEntrance(
          title: 'Entrance in the next square',
          longitude: (TerrainViewFixture.home.x - 0.5) * 180 / 512 - 180,
          isMain: false,
          station: 'test_cave.main.3',
        );
      });
      await showDrawn(tester);
      await openPanel(tester);
      await tester.tap(find.text('Upper entrance'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Entrance in the next square').last);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));

      // Of the square on the other side.
      phone.addGround(TerrainViewFixture.neighbour);
      await tester.runAsync(phone.announceGround);
      await until(tester, () => page().all<OpenTerrain>().isNotEmpty);
      expect(phone.view.shown, 1);
      expect(find.byType(TerrainCorrectionPanel), findsOneWidget);

      await tester.runAsync(phone.removeGround);
      await until(tester, () => phone.view.shown == 0);
      await tester.tap(find.text(t('terrain_view_download')));
      await settle(tester);
      await tester.tap(find.text(t('terrain_download')));
      await until(tester, () => phone.downloader.begun.isNotEmpty);
      expect(phone.downloader.begun, [TerrainViewFixture.home]);
      phone.downloader.finish();
      await settle(tester);
      await leave(tester);
    });

    testWidgets('asks for a check when the entrance has moved since', (
      tester,
    ) async {
      use(TerrainViewFixture());
      await tester.runAsync(() async {
        await phone.complete();
        final entrance = await phone.addEntrance(title: 'Moved since');
        await phone.db
            .into(phone.db.caveModelPlacement)
            .insert(
              CaveModelPlacementCompanion.insert(
                documentationFileUuid: phone.model!.uuid,
                cavePlaceUuid: entrance,
                turnDegrees: 0,
                shiftEast: 0,
                shiftNorth: 0,
                shiftUp: 3,
                // Of no entrance at all: the value has 16 bits.
                entranceCheck: -1,
                updatedAt: 1,
              ),
            );
      });
      await showDrawn(tester);
      expect(find.text(t('terrain_view_needs_check')), findsOneWidget);
      expect(page().all<SetTerrainCave>().single.cave!.placement.altitudeM, 3);
      await openPanel(tester);
      await tester.tap(find.text(t('save')));
      await until(
        tester,
        () => find.text(t('terrain_view_needs_check')).evaluate().isEmpty,
      );
      await leave(tester);
    });
  });

  group('the layers', () {
    const row = ListTile;
    Future<void> openPanel(WidgetTester tester) async {
      await tester.tap(find.byTooltip(t('terrain_layers')));
      await tester.pumpAndSettle();
    }

    Future<void> choose(WidgetTester tester, String name) async {
      await tester.ensureVisible(find.text(name));
      await tester.tap(find.text(name));
      await settle(tester);
    }

    Future<void> closePanel(WidgetTester tester) async {
      Navigator.of(tester.element(find.byType(TerrainLayersPanel))).pop();
      await tester.pumpAndSettle();
    }

    String offline(String map) => t('terrain_layers_offline', {'map': map});

    testWidgets('every online map is marked as online only', (tester) async {
      use(TerrainViewFixture());
      await tester.runAsync(phone.complete);
      await showDrawn(tester);
      await openPanel(tester);
      final mark = find.text(t('terrain_layers_online_only'));
      expect(mark, findsNWidgets(builtInTileSources.length));
      for (final source in builtInTileSources) {
        expect(
          find.descendant(
            of: find.ancestor(
              of: find.text(source.name),
              matching: find.byType(row),
            ),
            matching: mark,
          ),
          findsOneWidget,
          reason: source.id,
        );
      }
      expect(find.text(t('terrain_layers_own_none')), findsOneWidget);
      expect(find.text(t('terrain_layers_online_protected')), findsNothing);
      expect(find.text(t('terrain_layers_online_unknown')), findsNothing);
      await closePanel(tester);
      await leave(tester);
    });

    testWidgets('map files that are not looked for are not said to be '
        'missing', (tester) async {
      use(TerrainViewFixture());
      await tester.runAsync(() async {
        await phone.complete();
        await phone.container.read(configurationRepositoryProvider).writeJson(
          mapMbtilesConfigKey,
          {'autoLoad': false},
        );
      });
      await showDrawn(tester);
      await openPanel(tester);
      expect(find.text(t('terrain_layers_own_none')), findsNothing);
      expect(
        find.text(
          t('terrain_layers_own_off', {'setting': t('map_mbtiles_auto_load')}),
        ),
        findsOneWidget,
      );
      await closePanel(tester);
      await leave(tester);
    });

    testWidgets('a map is laid once the cave stands, with its credit, and '
        'is there the next time', (tester) async {
      use(TerrainViewFixture());
      await tester.runAsync(phone.complete);
      await showDrawn(tester);
      expect(page().all<SetTerrainMap>(), isEmpty);
      await openPanel(tester);
      await choose(tester, 'OpenStreetMap');
      expect(
        (page().all<SetTerrainMap>().single.map! as OnlineMap).source.id,
        'osm',
      );
      await closePanel(tester);
      await tester.tap(find.byIcon(Icons.copyright));
      await tester.pumpAndSettle();
      expect(find.textContaining('Invented survey, Nobody'), findsOneWidget);
      expect(
        find.textContaining('© OpenStreetMap contributors'),
        findsOneWidget,
      );
      await leave(tester);

      phone.view.pages.clear();
      await show(tester);
      await until(tester, () => phone.view.pages.isNotEmpty);
      page().say(const TerrainSceneReady());
      page().say(const TerrainGroundDrawn());
      expect(
        page().all<SetTerrainMap>(),
        isEmpty,
        reason: 'a slow network must not hold up the cave',
      );
      page().say(_drawn);
      expect(page().all<SetTerrainMap>(), hasLength(1));

      // A page opened anew by the system knows of no map.
      page().sent.clear();
      page()
        ..say(const TerrainPageReopened())
        ..say(const TerrainSceneReady())
        ..say(const TerrainGroundDrawn())
        ..say(_drawn);
      expect(page().all<SetTerrainMap>(), hasLength(1));
      await tester.pump();
      await leave(tester);
    });

    testWidgets('without a network the shading stays, with a note', (
      tester,
    ) async {
      use(TerrainViewFixture()..network = NetworkKind.none);
      await tester.runAsync(() async {
        await phone.complete();
        await phone.container.read(configurationRepositoryProvider).writeJson(
          terrainViewLayersKey,
          {'map': 'osm'},
        );
      });
      await showDrawn(tester);
      expect(find.text(offline('OpenStreetMap')), findsOneWidget);
      expect(page().all<SetTerrainMap>(), isEmpty);

      phone.network = NetworkKind.wifi;
      await tester.tap(find.text(t('retry')));
      await settle(tester);
      expect(find.text(offline('OpenStreetMap')), findsNothing);
      final map = page().all<SetTerrainMap>().single.map!;

      // The network goes while the page fetches.
      await tester.runAsync(() async {
        for (var i = 0; i < 6; i++) {
          await map.tile(const SourceTileId(1, 0, 0));
        }
      });
      await tester.pump();
      expect(page().all<SetTerrainMap>().last.map, isNull);
      expect(find.text(offline('OpenStreetMap')), findsOneWidget);
      await leave(tester);
    });

    testWidgets('a kept online map is not laid over a protected cave until '
        'the caver asks for it there', (tester) async {
      use(TerrainViewFixture());
      await tester.runAsync(() async {
        await phone.complete();
        await markProtection(phone.db, phone.cave);
        await phone.container.read(configurationRepositoryProvider).writeJson(
          terrainViewLayersKey,
          {'map': 'osm'},
        );
      });
      await showDrawn(tester);
      final note = find.text(
        t('terrain_layers_withheld', {'map': 'OpenStreetMap'}),
      );
      expect(note, findsOneWidget);
      expect(page().all<SetTerrainMap>(), isEmpty);

      await openPanel(tester);
      expect(find.text(t('terrain_layers_online_protected')), findsOneWidget);
      expect(
        tester
            .widget<RadioGroup<String>>(find.byType(RadioGroup<String>))
            .groupValue,
        TerrainLayersController.shadingId,
      );
      await closePanel(tester);

      await tester.tap(find.text(t('terrain_layers_show_here')));
      await settle(tester);
      expect(note, findsNothing);
      expect(page().all<SetTerrainMap>().single.map, isA<OnlineMap>());
      await leave(tester);

      phone.view.pages.clear();
      await showDrawn(tester);
      expect(note, findsOneWidget);
      expect(page().all<SetTerrainMap>(), isEmpty);
      // The shading, though marked already, can be chosen for good.
      await openPanel(tester);
      await choose(tester, t('terrain_layers_shading'));
      await closePanel(tester);
      expect(note, findsNothing);
      await openPanel(tester);
      await choose(tester, 'OpenTopoMap');
      await closePanel(tester);
      expect(page().all<SetTerrainMap>().single.map, isA<OnlineMap>());
      await leave(tester);
    });

    testWidgets('while it is not known which caves are protected, this one '
        'may be', (tester) async {
      use(TerrainViewFixture());
      await tester.runAsync(() async {
        await phone.complete();
        await leaveMarksMissing(phone.db, phone.cave);
        await phone.container.read(configurationRepositoryProvider).writeJson(
          terrainViewLayersKey,
          {'map': 'osm'},
        );
      });
      await showDrawn(tester);
      expect(
        find.text(
          t('terrain_layers_withheld_unknown', {'map': 'OpenStreetMap'}),
        ),
        findsOneWidget,
      );
      expect(page().all<SetTerrainMap>(), isEmpty);
      await openPanel(tester);
      expect(find.text(t('terrain_layers_online_unknown')), findsOneWidget);
      await closePanel(tester);
      await leave(tester);
    });

    testWidgets('a map file of the caver is laid without a network', (
      tester,
    ) async {
      use(TerrainViewFixture()..network = NetworkKind.none);
      await tester.runAsync(() async {
        await phone.complete();
        final maps = Directory(p.join(phone.documents.path, 'mbtiles'))
          ..createSync();
        writeInventedMbTiles(
          p.join(maps.path, 'here.mbtiles'),
          picture: Uint8List(20),
          bounds: '24,45,26,47',
          name: 'Map of here',
        );
        writeInventedMbTiles(
          p.join(maps.path, 'there.mbtiles'),
          picture: Uint8List(20),
          bounds: '1,1,2,2',
          name: 'Map of elsewhere',
        );
      });
      await showDrawn(tester);
      await openPanel(tester);
      final elsewhere = find.text(t('terrain_layers_not_here'));
      expect(elsewhere, findsOneWidget);
      expect(
        find.ancestor(
          of: elsewhere,
          matching: find.widgetWithText(row, 'Map of elsewhere'),
        ),
        findsOneWidget,
      );
      await choose(tester, 'Map of here');
      await until(tester, () => page().all<SetTerrainMap>().isNotEmpty);
      expect(page().all<SetTerrainMap>().single.map, isA<OwnMap>());
      await closePanel(tester);
      await leave(tester);
    });

    testWidgets('shows the entrances of other caves on this ground, unless '
        'they are not wanted', (tester) async {
      use(TerrainViewFixture());
      late Uuid other;
      await tester.runAsync(() async {
        await phone.complete();
        other = await phone.addOtherCave();
        await phone.addOtherCave(title: 'Far away', latitude: 10);
      });
      await showDrawn(tester);
      final marks = page().all<SetTerrainEntrances>().single.entrances;
      expect([for (final mark in marks) mark.isOther], [false, true]);
      expect(marks.last.id, '$other');
      page().say(TerrainEntranceTapped('$other'));
      await tester.pump();
      expect(find.text('Other cave'), findsOneWidget);
      await drainToasts(tester);

      page().sent.clear();
      await openPanel(tester);
      await tester.tap(find.text(t('terrain_layers_others')));
      await tester.pumpAndSettle();
      expect(page().all<SetTerrainEntrances>().single.entrances, hasLength(1));
      await closePanel(tester);
      await leave(tester);
    });

    for (final locale in ['en', 'ro']) {
      testWidgets('fit every device, in $locale', (tester) async {
        await tester.runAsync(() => LocServ.inst.setLocale(locale));
        addTearDown(() => LocServ.inst.setLocale('en'));
        use(TerrainViewFixture());
        await tester.runAsync(phone.complete);
        for (final profile in deviceProfiles) {
          LayoutHarness.applyProfile(tester, profile);
          tester.platformDispatcher.textScaleFactorTestValue =
              profile.textScale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final before = phone.view.pages.length;
          await show(tester);
          await until(tester, () => phone.view.pages.length > before);
          page()
            ..say(const TerrainSceneReady())
            ..say(const TerrainGroundDrawn())
            ..say(_drawn);
          await tester.pump();
          await openPanel(tester);
          expect(tester.takeException(), isNull, reason: '$profile');
          await tester.ensureVisible(find.text(builtInTileSources.last.name));
          await tester.pump();
          expect(tester.takeException(), isNull, reason: '$profile');
          await closePanel(tester);
          await leave(tester);
        }
      });
    }
  });

  for (final locale in ['en', 'ro']) {
    for (final size in const [Size(360, 640), Size(640, 360)]) {
      for (final textScale in [1.0, 1.3, 2.0, 3.0]) {
        testWidgets('every button shows, or that there are more, on '
            '${size.width} x ${size.height} at text size $textScale, '
            'in $locale', (tester) async {
          await tester.runAsync(() => LocServ.inst.setLocale(locale));
          addTearDown(() => LocServ.inst.setLocale('en'));
          use(TerrainViewFixture());
          await tester.runAsync(() => phone.complete());
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = size
            // The bar with the time and the battery.
            ..padding = const FakeViewPadding(top: 24);
          tester.platformDispatcher.textScaleFactorTestValue = textScale;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await show(tester);
          await until(tester, () => phone.view.pages.isNotEmpty);
          page()
            ..say(const TerrainSceneReady())
            ..say(const TerrainGroundDrawn())
            ..say(_drawn);
          await tester.pump();
          await tester.pump();
          expect(tester.takeException(), isNull);
          final bar = find.byType(TerrainControlsBar);
          final buttons = find.descendant(
            of: bar,
            matching: find.byType(InkWell),
          );
          expect(buttons, findsNWidgets(6));
          final shown = tester.getRect(bar).intersect(Offset.zero & size);
          final allShow = List.generate(
            6,
            (i) => tester.getRect(buttons.at(i)),
          ).every((r) => shown.contains(r.topLeft) && r.bottom <= shown.bottom);
          // Android goes up to twice the usual size.
          if (textScale <= 2) expect(allShow, isTrue);
          if (!allShow) {
            final scrollbar = tester.widget<Scrollbar>(
              find.descendant(of: bar, matching: find.byType(Scrollbar)),
            );
            expect(scrollbar.thumbVisibility, isTrue);
            expect(
              scrollbar.controller!.position.maxScrollExtent,
              greaterThan(0),
            );
          }
          await leave(tester);
        });
      }
    }
  }

  for (final locale in ['en', 'ro']) {
    testWidgets('fits every device beside the picture, in $locale', (
      tester,
    ) async {
      await tester.runAsync(() => LocServ.inst.setLocale(locale));
      addTearDown(() => LocServ.inst.setLocale('en'));
      use(TerrainViewFixture());
      await tester.runAsync(() async {
        await phone.complete();
        await phone.addEntrance(
          title: 'An entrance with a name that is rather long',
          isMain: false,
          station: 'test_cave.main.3',
        );
      });
      for (final profile in deviceProfiles) {
        LayoutHarness.applyProfile(tester, profile);
        tester.platformDispatcher.textScaleFactorTestValue = profile.textScale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final before = phone.view.pages.length;
        await show(tester);
        await until(tester, () => phone.view.pages.length > before);
        page()
          ..say(const TerrainSceneReady())
          ..say(const TerrainGroundDrawn())
          ..say(_drawn)
          ..say(const TerrainGraphicsLost());
        await tester.pump();
        void check(Finder controls) {
          expect(tester.takeException(), isNull, reason: '$profile');
          final view = tester.getRect(find.byKey(phone.view.keyOf(page())));
          final beside = tester.getRect(controls);
          expect(view.overlaps(beside), isFalse, reason: '$profile');
          expect(view.shortestSide, greaterThan(150), reason: '$profile');
        }

        check(find.byType(TerrainControlsBar));
        await tester.ensureVisible(find.text(t('terrain_view_adjust')));
        await tester.tap(find.text(t('terrain_view_adjust')));
        await tester.pump();
        check(find.byType(TerrainCorrectionPanel));
        final save = tester.getRect(find.text(t('save')));
        expect(
          (Offset.zero & profile.size).contains(save.center),
          isTrue,
          reason: '$profile',
        );
        page().say(const TerrainSceneFailed(TerrainSceneFailure.tooOld));
        await tester.pump();
        expect(tester.takeException(), isNull, reason: '$profile');
        await leave(tester);
      }
    });
  }
}
