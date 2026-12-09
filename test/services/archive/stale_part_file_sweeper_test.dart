import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/services/archive/stale_part_file_sweeper.dart';

/// A `.part` left by a killed run, for a file no later archive carries, is
/// never overwritten by a next attempt, so it is swept once it is old enough
/// that no write can still be filling it. Every file here is invented.
void main() {
  late Directory docs;
  final twoDaysAgo = DateTime.now().subtract(const Duration(days: 2));

  setUp(() async {
    docs = await Directory.systemTemp.createTemp('speleoloc_part_sweep_');
  });

  tearDown(() async {
    if (await docs.exists()) await docs.delete(recursive: true);
  });

  Future<File> file(String relPath, {DateTime? modified}) async {
    final f = File(p.join(docs.path, relPath));
    await f.parent.create(recursive: true);
    await f.writeAsString('invented partial bytes');
    if (modified != null) await f.setLastModified(modified);
    return f;
  }

  test('sweeps stale .part files in the documentation and map folders and '
      'keeps fresh ones', () async {
    final staleDoc = await file(
      'documentation_files/photo.jpg.part',
      modified: twoDaysAgo,
    );
    final staleMap = await file(
      'cave_0190a1b2/raster_1.png.part',
      modified: twoDaysAgo,
    );
    final staleBeacon = await file(
      'beacon_photos/tag.jpg.part',
      modified: twoDaysAgo,
    );
    final fresh = await file('documentation_files/video.mp4.part');

    final swept = await const StalePartFileSweeper().sweep(() async => docs);

    expect(swept, 3);
    expect(await staleDoc.exists(), isFalse);
    expect(await staleMap.exists(), isFalse);
    expect(await staleBeacon.exists(), isFalse);
    expect(await fresh.exists(), isTrue);
  });

  test('leaves whole files, server partials and other folders alone', () async {
    final kept = [
      await file('documentation_files/photo.jpg', modified: twoDaysAgo),
      // Resumable server fetches, swept by their own rules.
      await file(
        'documentation_files/.silexgis_partial/doc_1.part',
        modified: twoDaysAgo,
      ),
      await file('cave_0190a1b2/.raster_x.v1.part', modified: twoDaysAgo),
      await file('elsewhere/thing.part', modified: twoDaysAgo),
      await file('top_level.part', modified: twoDaysAgo),
    ];

    final swept = await const StalePartFileSweeper().sweep(() async => docs);

    expect(swept, 0);
    for (final f in kept) {
      expect(await f.exists(), isTrue, reason: f.path);
    }
  });

  test('a documents folder that cannot be found sweeps nothing', () async {
    expect(
      await const StalePartFileSweeper().sweep(
        () async => throw const FileSystemException('no documents folder'),
      ),
      0,
    );
    await docs.delete(recursive: true);
    expect(await const StalePartFileSweeper().sweep(() async => docs), 0);
  });
}
