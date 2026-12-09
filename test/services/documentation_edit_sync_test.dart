import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/documentation_byte_edit_service.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_copy_repository.dart';

import '../support/sync_device.dart';

/// A document edited on one phone reaches another phone that already holds
/// the earlier version: the row update and the new content both arrive, so
/// the second phone never shows old bytes under the new hash.
void main() {
  late SyncTestDevice a;
  late SyncTestDevice b;
  late Directory exchange;

  setUp(() async {
    a = await SyncTestDevice.create();
    b = await SyncTestDevice.create();
    exchange = await Directory.systemTemp.createTemp('speleoloc_doc_edit_');
  });
  tearDown(() async {
    await a.db.close();
    await b.db.close();
    await exchange.delete(recursive: true);
    await a.assetsDir.delete(recursive: true);
    await b.assetsDir.delete(recursive: true);
  });

  DocumentationByteEditService editorOn(SyncTestDevice device) =>
      DocumentationByteEditService(
        db: device.db,
        logger: device.logger,
        currentUser: device.currentUser,
        copies: SilexgisFileCopyRepository(device.db),
        baseDir: () async => device.assetsDir,
      );

  Future<void> send(SyncTestDevice from, SyncTestDevice to, String name) async {
    final zip = await from.sync.exportToZip(
      exchange.path,
      filenameHint: name,
      includeDocumentationFiles: true,
      includeRasterMaps: false,
    );
    await to.sync.importFromZip(zip.path);
  }

  Future<DocumentationFile> row(SyncTestDevice device, Uuid id) =>
      (device.db.select(
        device.db.documentationFiles,
      )..where((t) => t.uuid.equalsValue(id))).getSingle();

  Future<Uuid> seed(String relPath, List<int> bytes, String fileType) async {
    final id = Uuid.v7();
    final file = File('${a.assetsDir.path}/$relPath');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes);
    await a.db
        .into(a.db.documentationFiles)
        .insert(
          DocumentationFilesCompanion.insert(
            uuid: id,
            title: 'Invented $fileType',
            fileName: relPath,
            fileSize: bytes.length,
            fileType: fileType,
          ).copyWith(
            fileHash: Value(sha256.convert(bytes).toString()),
            createdAt: Value(DateTime.now().millisecondsSinceEpoch),
          ),
        );
    await a.logger.logInsert('documentation_files', id);
    return id;
  }

  // The editors of every kind save through the same service; what differs
  // is the bytes, text or not.
  for (final (kind, fileType, ext, first, second) in [
    (
      'note',
      'text_document',
      'txt',
      utf8.encode('invented first draft'),
      utf8.encode('invented second draft'),
    ),
    (
      'recording',
      'audio',
      'wav',
      List<int>.generate(512, (i) => i * 7 % 256),
      List<int>.generate(640, (i) => i * 13 % 256),
    ),
    (
      'picture',
      'image',
      'png',
      [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1, 2, 3],
      [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 4, 5, 6, 7],
    ),
  ]) {
    test('an edited $kind reaches a phone that has the old version', () async {
      final relPath = 'documentation_files/doc_1_invented_$kind.$ext';
      final id = await seed(relPath, first, fileType);

      await send(a, b, 'first');
      expect(
        await File('${b.assetsDir.path}/$relPath').readAsBytes(),
        first,
        reason: 'the peer starts with the first version',
      );

      await tick();
      await editorOn(
        a,
      ).save(await row(a, id), Uint8List.fromList(second), title: 'Edited');
      await send(a, b, 'second');

      final onA = await row(a, id);
      final onB = await row(b, id);
      expect(onB.title, 'Edited');
      expect(onB.fileName, onA.fileName);
      expect(onB.fileHash, sha256.convert(second).toString());
      final bytesOnB = await File(
        '${b.assetsDir.path}/${onB.fileName}',
      ).readAsBytes();
      expect(bytesOnB, second);
      expect(sha256.convert(bytesOnB).toString(), onB.fileHash);
      // Gone from the phone that edited it, and so from this one: nothing
      // names it any more.
      expect(File('${a.assetsDir.path}/$relPath').existsSync(), isFalse);
      expect(File('${b.assetsDir.path}/$relPath').existsSync(), isFalse);
    });
  }

  test('the earlier version stays on a phone where another document still '
      'names it', () async {
    const relPath = 'documentation_files/doc_1_invented_shared.txt';
    final id = await seed(
      relPath,
      utf8.encode('invented first draft'),
      'text_document',
    );
    await send(a, b, 'first');
    await b.db
        .into(b.db.documentationFiles)
        .insert(
          DocumentationFilesCompanion.insert(
            uuid: Uuid.v7(),
            title: 'Invented twin',
            fileName: relPath,
            fileSize: 20,
            fileType: 'text_document',
          ),
        );

    await tick();
    await editorOn(a).save(
      await row(a, id),
      Uint8List.fromList(utf8.encode('invented second draft')),
    );
    await send(a, b, 'second');

    expect((await row(b, id)).fileName, isNot(relPath));
    expect(File('${b.assetsDir.path}/$relPath').existsSync(), isTrue);
  });

  test('a document deleted on another phone leaves its file here', () async {
    // Whether a deleted document takes its file along is not settled: the
    // deleting phone may keep the caver's own file.
    const relPath = 'documentation_files/doc_1_invented_deleted.txt';
    final id = await seed(relPath, utf8.encode('invented'), 'text_document');
    await send(a, b, 'first');

    await tick();
    await a.documents.deleteDocumentationFile(id);
    await send(a, b, 'second');

    expect(await b.uuidsOf('documentation_files'), isNot(contains(id)));
    expect(File('${b.assetsDir.path}/$relPath').existsSync(), isTrue);
  });

  test('a document left unchanged is not copied again', () async {
    final kept = await seed(
      'documentation_files/doc_1_invented_kept.txt',
      utf8.encode('invented, never edited'),
      'text_document',
    );
    final edited = await seed(
      'documentation_files/doc_2_invented_edited.txt',
      utf8.encode('invented first draft'),
      'text_document',
    );
    await send(a, b, 'first');
    await tick();
    await editorOn(a).save(
      await row(a, edited),
      Uint8List.fromList(utf8.encode('invented second draft')),
    );

    final zip = await a.sync.exportToZip(
      exchange.path,
      filenameHint: 'second',
      includeDocumentationFiles: true,
      includeRasterMaps: false,
    );
    final report = await b.sync.importFromZip(zip.path);

    expect(report.filesCopied, 1);
    expect(report.filesSkipped, greaterThanOrEqualTo(1));
    expect((await row(b, kept)).fileHash, (await row(a, kept)).fileHash);
  });
}
