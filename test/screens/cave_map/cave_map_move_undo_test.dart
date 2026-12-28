import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_map/cave_map_clustered_places.dart';
import 'package:speleoloc/screens/cave_map/cave_map_page.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

import '../../support/fake_location_service.dart';
import '../../support/layout_harness.dart';
import '../../support/pump_app.dart';

/// Moving a place on the surface map says which place moved and takes the
/// move back. The place and its coordinates are invented.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late Directory root;
  late Uuid place;

  setUp(() {
    root = Directory.systemTemp.createTempSync('cave_map_move_undo_test');
    mockPathProvider(documents: root);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => root.path,
        );
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        locationServiceProvider.overrideWithValue(FakeLocationService()),
      ],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    root.deleteSync(recursive: true);
  });

  final t = LocServ.inst.t;

  Future<(double?, double?, double?)> stored(WidgetTester tester) async {
    final p = await tester.runAsync(
      () => container.read(cavePlaceRepositoryProvider).findById(place),
    );
    return (p!.latitude, p.longitude, p.altitude);
  }

  CaveMapClusteredPlaces markers(WidgetTester tester) => tester
      .widget<CaveMapClusteredPlaces>(find.byType(CaveMapClusteredPlaces));

  Future<void> startMoving(WidgetTester tester) async {
    markers(tester).onTap(markers(tester).visibleItems.single);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byTooltip(t('map_place_set_location')));
    await settleWithRealTime(tester, rounds: 3);
  }

  testWidgets('the move is undone, and the next one can be confirmed under '
      'the message', (tester) async {
    await tester.runAsync(() async {
      await setAutoToursDisabled(true);
      final cave = await container
          .read(caveRepositoryProvider)
          .addCave('Invented cave');
      place = await container
          .read(cavePlaceRepositoryProvider)
          .addCavePlaceFromCompanion(
            CavePlacesCompanion.insert(
              uuid: Uuid.v7(),
              title: 'Invented hall',
              caveUuid: cave,
              latitude: const Value(45.5),
              longitude: const Value(22.5),
              altitude: const Value(700),
            ),
          );
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: (context, child) => Stack(
            children: [
              SizedBox.expand(child: child),
              const AppToastHost(),
            ],
          ),
          home: const CaveMapPage(),
        ),
      ),
    );
    await settleWithRealTime(tester);

    await startMoving(tester);
    await tester.tapAt(
      tester.getCenter(find.byType(FlutterMap)) - const Offset(60, 60),
    );
    // Past the map's double-tap window, after which the tap lands.
    await settleWithRealTime(tester);
    await tester.tap(find.text(t('map_place_confirm')));
    await settleWithRealTime(tester);

    final moved = await stored(tester);
    expect(moved.$1, isNot(45.5));
    expect(moved.$2, isNot(22.5));
    expect(moved.$3, 700);
    expect(
      find.textContaining('Location updated for "Invented hall'),
      findsOneWidget,
    );

    final undo = find.widgetWithText(TextButton, t('undo'));
    await startMoving(tester);
    expect(
      tester.getRect(undo).bottom,
      lessThanOrEqualTo(tester.getRect(find.text(t('map_place_confirm'))).top),
    );
    await tester.tap(find.text(t('cancel')));
    await settleWithRealTime(tester, rounds: 2);

    await tester.tap(undo);
    await settleWithRealTime(tester);

    expect(await stored(tester), (45.5, 22.5, 700.0));
    final shown = markers(tester).visibleItems.single.point;
    expect((shown.latitude, shown.longitude), (45.5, 22.5));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 9));
    await settleWithRealTime(tester, rounds: 3);
  });
}
