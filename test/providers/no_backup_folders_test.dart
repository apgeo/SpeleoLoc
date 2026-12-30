import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/providers/cave_geometry_providers.dart';
import 'package:speleoloc/providers/device_storage_providers.dart';
import 'package:speleoloc/providers/terrain_area_providers.dart';
import 'package:speleoloc/services/storage/device_storage.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// What draws a cave, or tells where one is, lies only in the folder that
/// backups and exports leave alone.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ground areas and cave geometry lie in the no-backup folder', () async {
    final root = Directory.systemTemp.createTempSync('no_backup_');
    addTearDown(() => root.deleteSync(recursive: true));
    final noBackup = Directory(p.join(root.path, 'no_backup'))..createSync();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      PlatformDeviceStorage.channel,
      (call) async => call.method == 'noBackupDirectory' ? noBackup.path : null,
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        PlatformDeviceStorage.channel,
        null,
      ),
    );
    final container = ProviderContainer(
      overrides: [
        deviceStorageProvider.overrideWithValue(
          PlatformDeviceStorage(
            platform: TargetPlatform.android,
            supportDir: () async => throw StateError('not to be used'),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    final geometry = await container.read(caveGeometryDirectoryProvider)();
    expect(geometry.path, p.join(noBackup.path, 'cave_geometry'));

    final draft = await container
        .read(terrainAreaStoreProvider)
        .beginDraft(
          const TerrainAreaKey(
            sourceId: 'mapterhorn',
            fullLevel: 13,
            cell: GroundTileId(9, 1, 100),
          ),
        );
    expect(p.dirname(draft.areaPath), p.join(noBackup.path, 'terrain_areas'));
    await draft.end();
  });
}
