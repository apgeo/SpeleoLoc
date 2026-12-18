import 'dart:io';

import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_map/cave_map_page.dart';
import 'package:speleoloc/services/cave_place_repository.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/load_error_view.dart';

import '../../support/layout_harness.dart';
import '../../support/pump_app.dart';

/// The surface map says so when its places cannot be read and offers a
/// retry, and leaving it then does not store default map preferences over
/// the ones the caver saved.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late Directory root;
  late bool failing;

  setUp(() {
    failing = false;
    root = Directory.systemTemp.createTempSync('cave_map_load_error_test');
    mockPathProvider(documents: root);
    // The map's tile layer also asks for a cache folder.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => root.path,
        );
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        cavePlaceRepositoryProvider.overrideWith(
          (ref) => _FlakyPlaces(
            () => failing,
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
    root.deleteSync(recursive: true);
  });

  testWidgets('error view, retry, map', (tester) async {
    failing = true;
    await pumpScreen(tester, container, const CaveMapPage());

    expect(find.byType(LoadErrorView), findsOneWidget);
    expect(find.text(LocServ.inst.t('map_load_failed')), findsOneWidget);
    expect(find.byType(FlutterMap), findsNothing);

    failing = false;
    await tester.tap(find.text(LocServ.inst.t('retry')));
    await settleWithRealTime(tester);

    expect(find.byType(LoadErrorView), findsNothing);
    expect(find.byType(FlutterMap), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('leaving after a failed load keeps the saved preferences', (
    tester,
  ) async {
    await tester.runAsync(
      () => container.read(configurationRepositoryProvider).writeJson(
        mapScreenPrefsKey,
        {'base': 'invented_base', 'overlays': <String>[]},
      ),
    );
    failing = true;
    await pumpScreen(tester, container, const CaveMapPage());
    expect(find.byType(LoadErrorView), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await settleWithRealTime(tester, rounds: 3);

    final saved = await tester.runAsync(
      () => container
          .read(configurationRepositoryProvider)
          .readJson(mapScreenPrefsKey),
    );
    expect(saved!['base'], 'invented_base');
  });
}

class _FlakyPlaces extends CavePlaceRepository {
  _FlakyPlaces(this._failing, super.db, super.user, super.logger);

  final bool Function() _failing;

  @override
  Future<List<CavePlace>> getCavePlacesWithCoordinates() async {
    if (_failing()) throw StateError('invented failure');
    return super.getCavePlacesWithCoordinates();
  }
}
