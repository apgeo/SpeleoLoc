import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/general_data/raster_map_form.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/widgets/filterable_list.dart';

import '../support/layout_harness.dart';
import '../support/pump_app.dart';

/// Reads that only restore a preference or draw a preview — a list's saved
/// sort, a map form's picture folder — fail quietly: the screen is usable
/// and nothing is reported as an unhandled error.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        configurationRepositoryProvider.overrideWith(
          (ref) => _UnreadableSorts(ref.watch(appDatabaseProvider)),
        ),
      ],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  testWidgets('a list whose saved sort cannot be read still lists', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      container,
      Scaffold(
        body: FilterableList<String>(
          items: const ['one', 'two'],
          keyOf: (s) => s,
          itemBuilder: (context, s, _) => Text(s),
          searchableText: (s) => s,
          persistKey: 'invented_list',
          enableBulkDelete: false,
        ),
      ),
    );

    expect(find.text('one'), findsOneWidget);
    expect(find.text('two'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a map form opens when the picture folder cannot be found', (
    tester,
  ) async {
    // No folder answer at all: looking for it throws.
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    messenger.setMockMethodCallHandler(channel, (call) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final map = await tester.runAsync(() async {
      final cave = await container
          .read(caveRepositoryProvider)
          .addCave('Invented cave');
      final maps = container.read(rasterMapRepositoryProvider);
      await maps.addRasterMap(
        RasterMapsCompanion.insert(
          uuid: Uuid.v7(),
          title: 'Invented map',
          mapType: 'plane view',
          fileName: 'invented.png',
          caveUuid: cave,
          orderIndex: const Value(0),
        ),
      );
      return (await maps.getRasterMaps(cave)).single;
    });

    await pumpScreen(
      tester,
      container,
      RasterMapForm(caveUuid: map!.caveUuid, rasterMap: map),
    );

    expect(find.text('Invented map'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

/// Saved list sorts cannot be read.
class _UnreadableSorts extends ConfigurationRepository {
  _UnreadableSorts(super.db);

  @override
  Future<String?> readString(String key) async {
    if (key.startsWith('filterable_sort_')) {
      throw StateError('invented failure');
    }
    return super.readString(key);
  }
}
