import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/silexgis/model/sync_file_links.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_file_store.dart';
import 'package:speleoloc/services/silexgis/silexgis_partial_file_locks.dart';

/// The name a fetched file is stored under decides which viewer opens it, so
/// it has to end in the extension of what the file is.
void main() {
  String nameFor(
    String title,
    String? mimeType, {
    SyncRendition rendition = SyncRendition.original,
  }) => SilexgisDocumentFileStore.fileNameFor(
    title: title,
    mimeType: mimeType,
    rendition: rendition,
  );

  group('a title ending in a version or a scale', () {
    test('gets the extension of its type after it', () {
      expect(nameFor('Topo v2.3', 'application/pdf'), 'Topo v2.3.pdf');
      expect(nameFor('Raport 2024.1', 'application/pdf'), 'Raport 2024.1.pdf');
      expect(nameFor('Plan sc.1.500', 'application/pdf'), 'Plan sc.1.500.pdf');
      expect(nameFor('IMG 3.5', 'image/jpeg'), 'IMG 3.5.jpg');
    });

    test('a dotted word that is not its type is kept in the name', () {
      expect(nameFor('Plan.v2', 'application/pdf'), 'Plan.v2.pdf');
      expect(nameFor('notes.txt', 'application/pdf'), 'notes.txt.pdf');
    });
  });

  group('a title that already names its type', () {
    test('is kept as it is', () {
      expect(nameFor('Plan.pdf', 'application/pdf'), 'Plan.pdf');
      expect(nameFor('Entrance.JPG', 'image/jpeg'), 'Entrance.JPG');
      expect(nameFor('Entrance.jpeg', 'image/jpeg'), 'Entrance.jpeg');
    });

    test('in a spelling no viewer here opens, takes the usual one', () {
      expect(nameFor('photo.jpe', 'image/jpeg'), 'photo.jpg');
      expect(nameFor('Sala.HEIF', 'image/heic'), 'Sala.heic');
      expect(nameFor('clip.qt', 'video/quicktime'), 'clip.mov');
      expect(nameFor('notes.text', 'text/plain'), 'notes.txt');
      expect(nameFor('clip.m4v', 'video/mp4'), 'clip.m4v');
    });

    test('of a type not known here, is kept as it is', () {
      expect(nameFor('Survey.tiff', 'image/tiff'), 'Survey.tiff');
      expect(nameFor('Survey', null), 'Survey');
    });
  });

  group('a picture the server drew', () {
    test('is named for its size, with the extension of the picture', () {
      expect(
        nameFor(
          'Plan.pdf',
          'image/jpeg',
          rendition: SyncRendition.picture(480),
        ),
        'Plan_480.jpg',
      );
      expect(
        nameFor('IMG 3.5', 'image/jpeg', rendition: SyncRendition.picture(160)),
        'IMG 3.5_160.jpg',
      );
    });
  });

  test('a title with nothing in it is still a name', () {
    expect(nameFor('  ', 'application/pdf'), 'document.pdf');
  });

  group('partial files', () {
    late Directory base;
    late SilexgisPartialFileLocks locks;
    final now = DateTime.utc(2026, 11, 27, 12);

    setUp(() async {
      base = await Directory.systemTemp.createTemp('silexgis_partials_');
      locks = SilexgisPartialFileLocks();
    });
    tearDown(() => base.delete(recursive: true));

    SilexgisDocumentFileStore store() =>
        SilexgisDocumentFileStore(baseDir: () async => base, locks: locks);

    /// A partial file left by a fetch [age] ago, released.
    Future<File> left(String id, Duration age) async {
      final partial = (await store().holdPartial(
        id,
        'v1',
        SyncRendition.original,
      ))!;
      await partial.parent.create(recursive: true);
      await partial.writeAsString('invented bytes');
      await partial.setLastModified(now.subtract(age));
      store().release(partial);
      return partial;
    }

    test('are held by one fetch at a time, across stores', () async {
      final first = await store().holdPartial(
        'doc',
        'v1',
        SyncRendition.original,
      );

      expect(first, isNotNull);
      expect(
        await store().holdPartial('doc', 'v1', SyncRendition.original),
        isNull,
      );
      // Another revision, or another form, is another file.
      expect(
        await store().holdPartial('doc', 'v2', SyncRendition.original),
        isNotNull,
      );

      store().release(first!);
      expect(
        await store().holdPartial('doc', 'v1', SyncRendition.original),
        isNotNull,
      );
    });

    test('nothing wrote to for long are swept; recent ones wait to be '
        'resumed', () async {
      final stale = await left(
        'stale',
        SilexgisDocumentFileStore.partialsKeptFor + const Duration(hours: 1),
      );
      final recent = await left('recent', const Duration(days: 1));

      expect(await store().sweepPartials(now: now), 1);

      expect(await stale.exists(), isFalse);
      expect(await recent.exists(), isTrue);
    });

    test('a fetch is writing into is never swept', () async {
      final held = await left('held', const Duration(days: 60));
      expect(
        await store().holdPartial('held', 'v1', SyncRendition.original),
        isNotNull,
      );

      expect(await store().sweepPartials(now: now), 0);

      expect(await held.exists(), isTrue);
    });

    test('with no partial folder, a sweep finds nothing', () async {
      expect(await store().sweepPartials(now: now), 0);
    });
  });
}
