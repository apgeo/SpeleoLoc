import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/cave_geometry_providers.dart';
import 'package:speleoloc/providers/database_swap_providers.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/services/silexgis/silexgis_sync_controller.dart';
import 'package:speleoloc/services/sync/ftp/ftp_sync_controller.dart';

import '../support/counting_geometry_sweeper.dart';
import '../support/sync_device.dart';

mixin _Runs on ChangeNotifier {
  bool isRunning = false;

  void run({required bool running}) {
    isRunning = running;
    notifyListeners();
  }
}

class _Ftp extends ChangeNotifier with _Runs implements FtpSyncController {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Silexgis extends ChangeNotifier
    with _Runs
    implements SilexgisSyncController {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The sweep of the cached cave geometry runs after whatever can take a
/// survey model away behind the app's back.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'when a document is deleted here, in whichever database is open',
    () async {
      final sweeper = CountingGeometrySweeper();
      final first = await SyncTestDevice.create();
      addTearDown(first.dispose);
      final second = await SyncTestDevice.create();
      addTearDown(second.dispose);
      var open = first;
      final container = ProviderContainer(
        overrides: [
          caveGeometrySweeperProvider.overrideWithValue(sweeper),
          appDatabaseProvider.overrideWith((ref) => open.db),
          ftpSyncControllerProvider.overrideWith((ref) => _Ftp()),
          silexgisSyncControllerProvider.overrideWith((ref) => _Silexgis()),
        ],
      );
      addTearDown(container.dispose);
      container.read(caveGeometrySyncSweepProvider);

      var expected = 0;
      for (final phone in [first, second]) {
        open = phone;
        container.invalidate(appDatabaseProvider);
        await container.pump();
        final document = await phone.documents.insertDocumentationFile(
          companion: DocumentationFilesCompanion.insert(
            uuid: Uuid.v7(),
            title: 'Invented model',
            fileName: 'invented.lox',
            fileSize: 1,
            fileType: 'survey_model',
          ),
        );
        await tick();
        expect(sweeper.sweeps, expected, reason: 'nothing has gone');
        await phone.documents.deleteDocumentationFile(document);
        await tick();
        expect(sweeper.sweeps, ++expected);
      }
    },
  );

  test('once after each sync run, of either kind', () async {
    final phone = await SyncTestDevice.create();
    addTearDown(phone.dispose);
    final sweeper = CountingGeometrySweeper();
    final ftp = _Ftp();
    final silexgis = _Silexgis();
    final container = ProviderContainer(
      overrides: [
        caveGeometrySweeperProvider.overrideWithValue(sweeper),
        appDatabaseProvider.overrideWithValue(phone.db),
        ftpSyncControllerProvider.overrideWith((ref) => ftp),
        silexgisSyncControllerProvider.overrideWith((ref) => silexgis),
      ],
    );
    addTearDown(container.dispose);
    container.read(caveGeometrySyncSweepProvider);

    var expected = 0;
    for (final controller in <_Runs>[ftp, silexgis]) {
      controller.run(running: true);
      controller.run(running: true);
      await container.pump();
      expect(sweeper.sweeps, expected, reason: 'not while it runs');
      controller.run(running: false);
      await container.pump();
      expect(sweeper.sweeps, ++expected);
    }
  });

  test('after the database was replaced', () async {
    final documents = await Directory.systemTemp.createTemp('sweep_swap_');
    addTearDown(() => documents.delete(recursive: true));
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => documents.path);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final sweeper = CountingGeometrySweeper();
    appDatabase = AppDatabase();
    final container = ProviderContainer(
      overrides: [
        caveGeometrySweeperProvider.overrideWithValue(sweeper),
        ftpSyncControllerProvider.overrideWith((ref) => _Ftp()),
        silexgisSyncControllerProvider.overrideWith((ref) => _Silexgis()),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(() => appDatabase.close());
    initRootContainer(container);

    await container
        .read(liveDatabaseSwapProvider)
        .replaceWith(
          null,
          afterOpen: (_) async =>
              expect(sweeper.sweeps, 0, reason: 'its files are not there yet'),
        );

    expect(sweeper.sweeps, 1);
  });
}
