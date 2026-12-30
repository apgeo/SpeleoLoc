import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/model_viewer_providers.dart';
import 'package:speleoloc/providers/terrain_view_providers.dart';
import 'package:speleoloc/screens/cave_map/cave_map_page.dart';
import 'package:speleoloc/screens/cave_map/cave_map_place_info_card.dart';
import 'package:speleoloc/screens/cave_map/cave_map_place_item.dart';
import 'package:speleoloc/screens/cave_model/cave_model_viewer_page.dart';
import 'package:speleoloc/screens/cave_places_list_page.dart';
import 'package:speleoloc/screens/terrain/terrain_view_page.dart';
import 'package:speleoloc/services/cave_model/model_viewer_event.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/model_viewer/model_viewer_controller.dart';

import '../../support/layout_harness.dart';
import '../../support/pump_app.dart';
import '../../support/terrain_view_fixture.dart';

/// The ways into the 3D terrain. Every cave and place is invented.
void main() {
  useLayoutHarness();

  late TerrainViewFixture phone;

  // Map pictures that failed in one test would fail while the next one builds.
  setUp(() {
    imageCache
      ..clear()
      ..clearLiveImages();
  });

  Finder button() => find.byTooltip(LocServ.inst.t('terrain_view_title'));

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  }

  Future<ProviderContainer> start(
    WidgetTester tester, {
    required bool offered,
    List<Override> overrides = const [],
  }) async {
    phone = TerrainViewFixture();
    addTearDown(() => phone.dispose());
    await tester.runAsync(phone.complete);
    final container = ProviderContainer(
      parent: phone.container,
      overrides: [
        terrainViewOfferedProvider.overrideWith((_) => offered),
        ...overrides,
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<TerrainViewPage> press(WidgetTester tester) async {
    await tester.tap(button());
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    return tester.widget<TerrainViewPage>(find.byType(TerrainViewPage));
  }

  for (final offered in [true, false]) {
    final how = offered ? 'offers' : 'hides';

    testWidgets('the list of places $how it', (tester) async {
      final container = await start(tester, offered: offered);
      await pumpScreen(
        tester,
        container,
        CavePlacesListPage(caveUuid: phone.cave),
      );
      await settle(tester);
      expect(button(), offered ? findsOneWidget : findsNothing);
      if (offered) expect((await press(tester)).caveUuid, phone.cave);
      await leave(tester);
    });

    testWidgets('the surface map $how it', (tester) async {
      final container = await start(tester, offered: offered);
      await pumpScreen(tester, container, const CaveMapPage());
      await settle(tester);
      expect(button(), offered ? findsOneWidget : findsNothing);
      if (offered) {
        final page = await press(tester);
        expect(page.caveUuid, isNull);
        expect(page.spot, isNotNull);
      }
      await leave(tester);
    });

    testWidgets('the card of a place on the map $how it', (tester) async {
      final container = await start(tester, offered: offered);
      final place = await tester.runAsync(
        () => phone.db.select(phone.db.cavePlaces).getSingle(),
      );
      await pumpScreen(
        tester,
        container,
        Align(
          alignment: Alignment.bottomCenter,
          child: CaveMapPlaceInfoCard(
            item: CaveMapPlaceItem(
              place: place!,
              caveTitle: 'Invented cave',
              point: const LatLng(
                TerrainViewFixture.latitude,
                TerrainViewFixture.longitude,
              ),
              label: 'Invented cave',
              isEntrance: true,
              isMainEntrance: true,
              isFocus: false,
            ),
            onClose: () {},
            terrainPage: () => TerrainViewPage(caveUuid: phone.cave),
          ),
        ),
      );
      expect(button(), offered ? findsOneWidget : findsNothing);
      expect(
        tester.getSize(find.byType(CaveMapPlaceInfoCard)).height,
        lessThan(250),
        reason: 'the map behind it stays in sight',
      );
      await leave(tester);
    });

    testWidgets('the 3D model $how it${offered ? ', put away first' : ''}', (
      tester,
    ) async {
      final models = _FakeModelViewer();
      final container = await start(
        tester,
        offered: offered,
        overrides: [modelViewerBuilderProvider.overrideWithValue(models.build)],
      );
      await pumpScreen(
        tester,
        container,
        CaveModelViewerPage(
          file: File(p.join(phone.documents.path, 'test_cave.lox')),
          title: 'Invented cave',
          model: phone.model,
          caveUuid: phone.cave,
        ),
      );
      await until(tester, () => models.addresses.isNotEmpty);
      models.report!(const ModelViewerLoaded(stations: 11));
      await tester.pump();
      expect(button(), offered ? findsOneWidget : findsNothing);
      if (offered) {
        final before = models.addresses.length;
        await tester.tap(button());
        await tester.pump();
        expect(find.byKey(_FakeModelViewer.key), findsNothing);
        expect(find.byType(TerrainViewPage), findsNothing);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        final page = tester.widget<TerrainViewPage>(
          find.byType(TerrainViewPage),
        );
        expect(page.model, phone.model);
        expect(page.caveUuid, phone.cave);

        await until(tester, () => phone.view.shown == 1);
        tester.state<NavigatorState>(find.byType(Navigator).first).pop();
        await until(tester, () => models.addresses.length > before);
        expect(phone.view.shown, 0, reason: 'two 3D views at once');
        await tester.pump(const Duration(seconds: 1));
        expect(find.byKey(_FakeModelViewer.key), findsOneWidget);
        expect(models.addresses.last, isNot(models.addresses.first));
      }
      await leave(tester);
    });
  }
}

/// Stands in for the 3D model viewer, and keeps the addresses it was given.
class _FakeModelViewer {
  static const key = Key('model');

  final addresses = <Uri>{};
  ValueChanged<ModelViewerEvent>? report;

  Widget build({
    required Uri pageUri,
    required ModelViewerController controller,
    required ValueChanged<ModelViewerEvent> onEvent,
  }) {
    addresses.add(pageUri);
    report = onEvent;
    return const SizedBox.expand(key: key);
  }
}
