import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/model_viewer_providers.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_model/cave_model_viewer_page.dart';
import 'package:speleoloc/screens/cave_model/model_station_search_sheet.dart';
import 'package:speleoloc/services/cave_model/model_viewer_settings.dart';
import 'package:speleoloc/services/cave_model/model_viewer_asset_server.dart';
import 'package:speleoloc/services/cave_model/model_splay_offset.dart';
import 'package:speleoloc/services/cave_model/model_viewer_command.dart';
import 'package:speleoloc/services/cave_model/model_viewer_event.dart';
import 'package:speleoloc/services/cave_model/place_station_mapping_repository.dart';
import 'package:speleoloc/services/cave_place_repository.dart';
import 'package:speleoloc/services/cave_repository.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/documentation_repository.dart';
import 'package:speleoloc/services/user_repository.dart';
import 'package:speleoloc/widgets/model_viewer/model_viewer_controller.dart';
import 'package:speleoloc/widgets/model_viewer/model_viewer_host.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

/// Mapping a cave's places to stations on the 3D screen, with the WebView
/// replaced by a stand-in and the real repositories on a memory database.
class _FakeViewer implements ModelViewerHost {
  ValueChanged<ModelViewerEvent>? report;
  final sent = <ModelViewerCommand>[];

  Widget build({
    required Uri pageUri,
    required ModelViewerController controller,
    required ValueChanged<ModelViewerEvent> onEvent,
  }) {
    report = onEvent;
    controller.attach(this);
    return const SizedBox.expand();
  }

  @override
  Future<void> send(ModelViewerCommand command) async => sent.add(command);

  List<ModelMark>? get lastMarks =>
      sent.whereType<SetModelMarks>().lastOrNull?.marks;
}

/// A store that refuses every write, as a full disk would.
class _RefusingMappings extends PlaceStationMappingRepository {
  _RefusingMappings(super.db, super.currentUser, super.logger);

  @override
  Future<CavePlaceModelStation> saveMapping({
    required Uuid cavePlaceUuid,
    required Uuid caveUuid,
    required Uuid documentationFileUuid,
    required String station,
    ModelSplayOffset? splay,
  }) => Future<CavePlaceModelStation>.error(Exception('disk full'));
}

void main() {
  late _FakeViewer viewer;
  late AppDatabase db;
  late Uuid cave;
  late CavePlace chamber;
  late DocumentationFile model;

  setUp(() async {
    viewer = _FakeViewer();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    late ChangeLogger logger;
    final user = CurrentUserService(
      db,
      UserRepository(db, () => logger),
      ConfigurationRepository(db),
    );
    await user.initialize();
    logger = ChangeLogger(db, user);
    final places = CavePlaceRepository(db, user, logger);
    cave = await CaveRepository(db, user, logger).addCave('Test Cave');
    await places.addCavePlace(cave, 'Chamber');
    await places.addCavePlace(cave, 'Sump');
    chamber = (await places.getCavePlaces(
      cave,
    )).firstWhere((p) => p.title == 'Chamber');
    final docs = DocumentationRepository(db, logger, user);
    final uuid = await docs.insertDocumentationFile(
      companion: DocumentationFilesCompanion.insert(
        uuid: Uuid.v7(),
        title: 'test_cave.lox',
        fileName: 'documentation_files/test_cave.lox',
        fileSize: 1,
        fileType: 'survey_model',
      ),
      parentLink: DocumentationGeofeatureLink(
        type: GeofeatureType.cave,
        geofeatureUuid: cave,
      ),
    );
    model = (await docs.findById(uuid))!;
  });

  tearDown(() => db.close());

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
  }

  Future<void> open(
    WidgetTester tester, {
    Uuid? focusPlaceUuid,
    bool choosesStation = false,
    Uuid? replayTripUuid,
    bool refusingStore = false,
    Set<String>? capabilities,
    bool toasts = false,
  }) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            if (refusingStore)
              placeStationMappingRepositoryProvider.overrideWith(
                (ref) => _RefusingMappings(
                  db,
                  ref.watch(currentUserServiceProvider),
                  ref.watch(changeLoggerProvider),
                ),
              ),
            modelViewerBuilderProvider.overrideWithValue(viewer.build),
            modelViewerAssetServerFactoryProvider.overrideWithValue(
              (file, format, engine) => ModelViewerAssetServer(
                loadAsset: (_) async => null,
                modelFile: file,
                format: format,
                engine: engine,
              ),
            ),
          ],
          child: MaterialApp(
            // A toast's timer outlives the screen; only a test that reads
            // one shows them.
            builder: toasts
                ? (context, child) => Stack(
                    children: [
                      SizedBox.expand(child: child),
                      const AppToastHost(),
                    ],
                  )
                : null,
            home: CaveModelViewerPage(
              file: File('test_data/cave_models/test_cave.lox'),
              title: 'Test Cave',
              model: model,
              caveUuid: cave,
              focusPlaceUuid: focusPlaceUuid,
              choosesStation: choosesStation,
              replayTripUuid: replayTripUuid,
            ),
          ),
        ),
      );
      for (var i = 0; i < 40 && viewer.report == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        await tester.pump();
      }
      viewer.report!(
        ModelViewerReady(
          engine: 'test',
          engineVersion: '0',
          capabilities: capabilities,
        ),
      );
      viewer.report!(const ModelViewerLoaded(stations: 11));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await settle(tester);
  }

  /// Drift closes a watched query on a zero-length timer once the screen
  /// lets go of it; the screen is taken down inside the test so that timer
  /// runs before the test ends.
  void flowTest(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, (tester) async {
        await body(tester);
        // A toast shown goes on its own timer.
        await tester.pump(const Duration(seconds: 7));
        await tester.pumpWidget(const SizedBox());
        for (var i = 0; i < 3; i++) {
          await tester.pump(const Duration(milliseconds: 10));
        }
      });

  Future<List<CavePlaceModelStation>> mappings() =>
      db.select(db.cavePlaceModelStations).get();

  flowTest('a tapped station is mapped to a place picked from the cave', (
    tester,
  ) async {
    await open(tester);
    expect(viewer.lastMarks, isEmpty);

    viewer.report!(const ModelViewerStationTapped(station: 'test_cave.main.3'));
    await settle(tester);
    await tester.tap(find.text('model_map_place_here'));
    await settle(tester);
    await tester.tap(find.text('Chamber'));
    await settle(tester);

    final saved = await tester.runAsync(mappings);
    expect(saved!.single.station, 'test_cave.main.3');
    expect(saved.single.cavePlaceUuid, chamber.uuid);
    await settle(tester);
    expect(viewer.lastMarks?.single.label, 'Chamber');
  });

  flowTest('a viewer opened again after its renderer died is told of the '
      'marks again', (tester) async {
    await open(tester, focusPlaceUuid: chamber.uuid);
    viewer.report!(const ModelViewerStationTapped(station: 'test_cave.main.3'));
    await settle(tester);
    expect(viewer.lastMarks?.single.label, 'Chamber');

    viewer.report!(const ModelViewerFailed(code: 'renderer', message: 'x'));
    await tester.pump();
    viewer
      ..sent.clear()
      ..report = null;
    await tester.runAsync(() async {
      await tester.tap(find.text('retry'));
      for (var i = 0; i < 40 && viewer.report == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        await tester.pump();
      }
    });
    viewer.report!(const ModelViewerLoaded(stations: 11));
    await settle(tester);

    expect(viewer.lastMarks?.single.label, 'Chamber');
  });

  flowTest('an unmapped place opens asking for its station', (tester) async {
    await open(tester, focusPlaceUuid: chamber.uuid);
    expect(find.text('model_pick_station_for'), findsOneWidget);

    viewer.report!(const ModelViewerStationTapped(station: 'test_cave.side.3'));
    await settle(tester);
    final saved = await tester.runAsync(mappings);
    expect(saved!.single.station, 'test_cave.side.3');
    expect(find.text('model_pick_station_for'), findsNothing);
  });

  flowTest('a place whose station the file lacks is asked for again, when that '
      'is what the caver came for', (tester) async {
    await tester.runAsync(
      () => db
          .into(db.cavePlaceModelStations)
          .insert(
            CavePlaceModelStationsCompanion.insert(
              uuid: Uuid.v7(),
              cavePlaceUuid: chamber.uuid,
              caveUuid: cave,
              documentationFileUuid: model.uuid,
              station: 'not_in_the_file.1',
            ),
          ),
    );
    await open(tester, focusPlaceUuid: chamber.uuid, choosesStation: true);
    expect(viewer.sent.whereType<FocusModelStation>(), isEmpty);
    expect(find.text('model_pick_station_for'), findsOneWidget);

    viewer.report!(const ModelViewerStationTapped(station: 'test_cave.side.3'));
    await settle(tester);
    final saved = await tester.runAsync(mappings);
    expect(saved!.single.station, 'test_cave.side.3');
    expect(find.text('model_pick_station_for'), findsNothing);
  });

  flowTest('with the places switched off, a caver who came to choose a '
      'station is told what to switch on', (tester) async {
    await tester.runAsync(
      () => ConfigurationRepository(db).writeJson(
        ModelViewerSettings.storageKey,
        const ModelViewerSettings(stationMapping: false).toJson(),
      ),
    );
    await open(tester, focusPlaceUuid: chamber.uuid, choosesStation: true);
    expect(find.text('model_pick_station_off'), findsOneWidget);
    expect(find.text('model_pick_station_for'), findsNothing);

    await tester.tap(find.text('trip_ready_turn_on'));
    await settle(tester);
    expect(find.text('model_pick_station_off'), findsNothing);
    expect(find.text('model_pick_station_for'), findsOneWidget);

    viewer.report!(const ModelViewerStationTapped(station: 'test_cave.side.3'));
    await settle(tester);
    final saved = await tester.runAsync(mappings);
    expect(saved!.single.station, 'test_cave.side.3');
  });

  flowTest('a station the store would not keep returns to browsing', (
    tester,
  ) async {
    await open(tester, focusPlaceUuid: chamber.uuid, refusingStore: true);
    expect(find.text('model_pick_station_for'), findsOneWidget);

    viewer.report!(const ModelViewerStationTapped(station: 'test_cave.side.3'));
    await settle(tester);

    expect(find.text('model_pick_station_for'), findsNothing);
    expect(await tester.runAsync(mappings), isEmpty);
  });

  flowTest('a mapped place opens on its station', (tester) async {
    await tester.runAsync(
      () => db
          .into(db.cavePlaceModelStations)
          .insert(
            CavePlaceModelStationsCompanion.insert(
              uuid: Uuid.v7(),
              cavePlaceUuid: chamber.uuid,
              caveUuid: cave,
              documentationFileUuid: model.uuid,
              station: 'test_cave.main.6',
            ),
          ),
    );
    await open(tester, focusPlaceUuid: chamber.uuid);
    final focus = viewer.sent.whereType<FocusModelStation>().last;
    expect(focus.station, 'test_cave.main.6');
    expect(viewer.lastMarks?.single.station, 'test_cave.main.6');
  });

  flowTest('a splay end picked on the model is mapped as needing review', (
    tester,
  ) async {
    await open(tester);
    viewer.report!(const ModelViewerStationTapped(station: 'test_cave.main.3'));
    await settle(tester);
    await tester.tap(find.text('model_map_splay_end'));
    await settle(tester);
    expect(
      viewer.sent.whereType<ShowSplayPicker>().single.station,
      'test_cave.main.3',
    );

    viewer.report!(
      ModelViewerEvent.decode(
        '{"v":1,"type":"splayPicked","station":"test_cave.main.3",'
        '"offset":[1.5,-0.5,2.25]}',
      )!,
    );
    await settle(tester);
    await tester.tap(find.text('Sump'));
    await settle(tester);

    final saved = (await tester.runAsync(mappings))!.single;
    expect(saved.needsReview, 1);
    expect(
      [saved.splayEast, saved.splayNorth, saved.splayUp],
      [1.5, -0.5, 2.25],
    );
  });

  flowTest('a trip replay on a page without trails says it cannot', (
    tester,
  ) async {
    await open(
      tester,
      replayTripUuid: Uuid.v7(),
      capabilities: {SetModelView.kind, FocusModelStation.kind},
      toasts: true,
    );
    expect(find.text('model_replay_not_in_viewer'), findsOneWidget);
    expect(viewer.sent.whereType<SetModelTrail>(), isEmpty);
    await tester.pump(const Duration(seconds: 3));
  });

  group('a newer version of the model', () {
    late CavePlace sump;

    Future<void> mapBoth(WidgetTester tester) async {
      await tester.runAsync(() async {
        sump = (await db.select(db.cavePlaces).get()).firstWhere(
          (p) => p.title == 'Sump',
        );
        for (final (place, station) in [
          (chamber, 'test_cave.main.6'),
          (sump, 'test_cave.old.2'),
        ]) {
          await db
              .into(db.cavePlaceModelStations)
              .insert(
                CavePlaceModelStationsCompanion.insert(
                  uuid: Uuid.v7(),
                  cavePlaceUuid: place.uuid,
                  caveUuid: cave,
                  documentationFileUuid: model.uuid,
                  station: station,
                ),
              );
        }
      });
    }

    Future<int> reviewOf(WidgetTester tester, CavePlace place) async =>
        (await tester.runAsync(
          mappings,
        ))!.firstWhere((m) => m.cavePlaceUuid == place.uuid).needsReview;

    flowTest('marks a place whose station it lacks for review and lists it '
        'apart', (tester) async {
      await mapBoth(tester);
      await open(tester, toasts: true);
      expect(viewer.sent.whereType<ListModelStations>(), hasLength(1));

      viewer.report!(
        const ModelStationList(names: ['test_cave.main.6', 'test_cave.main.7']),
      );
      await settle(tester);

      expect(await reviewOf(tester, sump), 1);
      expect(await reviewOf(tester, chamber), 0);
      expect(find.textContaining('model_stations_gone'), findsOneWidget);
      expect(
        find.byType(ModelStationSearchSheet),
        findsNothing,
        reason: 'the check is not the caver\'s search',
      );

      await tester.tap(find.byTooltip('model_mapped_places'));
      await settle(tester);
      expect(find.text('model_mapped_missing'), findsOneWidget);
      expect(
        find.text('test_cave.old.2 · model_mapped_station_gone'),
        findsOneWidget,
      );
      expect(find.text('test_cave.main.6'), findsOneWidget);
    });

    flowTest('leaves the places alone when it has their stations', (
      tester,
    ) async {
      await mapBoth(tester);
      await open(tester);
      viewer.report!(
        const ModelStationList(names: ['test_cave.main.6', 'test_cave.old.2']),
      );
      await settle(tester);

      expect(await reviewOf(tester, sump), 0);
      expect(await reviewOf(tester, chamber), 0);
      expect(find.textContaining('model_stations_gone'), findsNothing);
    });

    flowTest('a place marked so opens asking for its station again', (
      tester,
    ) async {
      await mapBoth(tester);
      await tester.runAsync(
        () =>
            (db.update(
              db.cavePlaceModelStations,
            )..where((t) => t.cavePlaceUuid.equalsValue(sump.uuid))).write(
              const CavePlaceModelStationsCompanion(needsReview: Value(1)),
            ),
      );
      await open(tester, focusPlaceUuid: sump.uuid);

      expect(find.text('model_pick_station_for'), findsOneWidget);
      expect(viewer.sent.whereType<FocusModelStation>(), isEmpty);
    });

    flowTest('the caver\'s own search still gets its list', (tester) async {
      await open(tester);
      viewer.report!(const ModelStationList(names: ['test_cave.main.6']));
      await settle(tester);
      expect(find.byType(ModelStationSearchSheet), findsNothing);

      await tester.tap(find.byTooltip('model_more'));
      await settle(tester);
      await tester.tap(find.text('model_search_station'));
      await settle(tester);
      viewer.report!(const ModelStationList(names: ['test_cave.main.6']));
      await settle(tester);
      expect(find.byType(ModelStationSearchSheet), findsOneWidget);
    });
  });
}
