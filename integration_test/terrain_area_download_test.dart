import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:speleoloc/providers/device_storage_providers.dart';
import 'package:speleoloc/providers/terrain_area_providers.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_downloads.dart';
import 'package:speleoloc/services/terrain/areas/terrain_grid.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// One real terrain area on a device: downloaded from the ground service,
/// converted, stored where no backup copies it, opened again and deleted.
///
/// Uses the network (7 to 14 MB), so it is run by hand and is not part of
/// the suite.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // Open fields in the plain east of Bucharest.
  final cell = TerrainGrid.cellAt(44.6, 27.4)!;

  testWidgets('an area is downloaded, reopened and deleted', (tester) async {
    await tester.runAsync(() async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final store = container.read(terrainAreaStoreProvider);
      final downloads = container.read(terrainAreaDownloadsProvider);
      final storage = container.read(deviceStorageProvider);

      final free = await storage.freeBytes();
      expect(free, greaterThan(0));

      final watch = Stopwatch()..start();
      downloads.start([cell], mayCost: true);
      while (downloads.isRunning) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      final item = downloads.items.single;
      expect(item.problem, isNull);
      expect(item.state, TerrainDownloadState.done);

      final area = (await store.list()).single;
      expect(area.isUsable, isTrue);
      debugPrintSynchronously(
        'terrain area: ${watch.elapsed.inSeconds} s, '
        '${area.sizeBytes} bytes kept, ${area.info!.groundTiles} ground and '
        '${area.info!.pictureTiles} picture tiles, ${free! ~/ (1 << 20)} MB '
        'were free\n${area.path}\n${area.info!.credits.join('\n')}',
      );

      final documents = await getApplicationDocumentsDirectory();
      expect(p.isWithin(documents.path, area.path), isFalse);
      expect(p.split(area.path), contains('no_backup'));
      if (Platform.isAndroid) {
        // Beside the documents folder: what `getNoBackupFilesDir` names.
        expect(
          p.canonicalize(Directory(area.path).parent.parent.path),
          p.join(p.dirname(p.canonicalize(documents.path)), 'no_backup'),
        );
      }
      expect(
        [for (final e in File(area.path).parent.listSync()) e.path],
        [area.path],
        reason: 'nothing unfinished is left behind',
      );

      // As after a restart: nothing of the first container is used.
      final later = ProviderContainer();
      addTearDown(later.dispose);
      final tiles = (await later.read(terrainAreaStoreProvider).open())!;
      final levels = await tiles.groundAvailable();
      expect(levels, hasLength(14));
      final corner = levels.last.first;
      final ground = await tiles.ground(
        GroundTileId(13, corner.startX, corner.startY),
      );
      expect(ground!.take(2), [0x1f, 0x8b], reason: 'gzip');
      expect(await tiles.picture(const SourceTileId(0, 0, 0)), isNotNull);
      await tiles.close();

      await store.delete(area.key);
      expect(File(area.path).existsSync(), isFalse);
      expect(await store.open(), isNull);
    });
  }, timeout: const Timeout(Duration(minutes: 5)));
}
