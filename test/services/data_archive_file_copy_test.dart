import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/data_archive_service.dart';
import 'package:speleoloc/services/data_export_import_repository.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_secure_token_store.dart';
import 'package:speleoloc/services/sync/sync_archive_service.dart';
import 'package:speleoloc/services/user_repository.dart';

/// Files an import copies into the documents folder reach their final name
/// only once whole: the merge import skips a name that exists, so a copy cut
/// short there would pass for the file for good.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory docs;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('speleoloc_archive_copy_');
    docs = await Directory(p.join(tempDir.path, 'docs')).create();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (call) async => null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => docs.path,
    );
  });

  tearDown(() async {
    await appDatabase.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<String> writeZip(
    Map<String, List<int>> files, {
    DocumentationFilesCompanion? record,
  }) async {
    final sourceFile = File(p.join(tempDir.path, 'speleo_loc.sqlite'));
    final source = AppDatabase.file(sourceFile);
    await source.customSelect('SELECT 1').get();
    if (record != null) {
      await source.into(source.documentationFiles).insert(record);
    }
    await source.close();
    final dbBytes = await sourceFile.readAsBytes();
    final zip = Archive()
      ..addFile(ArchiveFile('speleo_loc.sqlite', dbBytes.length, dbBytes));
    for (final MapEntry(key: name, value: bytes) in files.entries) {
      zip.addFile(ArchiveFile(name, bytes.length, bytes));
    }
    final zipPath = p.join(tempDir.path, 'export.zip');
    await File(zipPath).writeAsBytes(ZipEncoder().encode(zip)!);
    await sourceFile.delete();
    return zipPath;
  }

  Future<SyncImportReport> merge(
    String zipPath, {
    DocumentationFilesCompanion? localRecord,
  }) async {
    appDatabase = AppDatabase.forTesting(NativeDatabase.memory());
    if (localRecord != null) {
      await appDatabase
          .into(appDatabase.documentationFiles)
          .insert(localRecord);
    }
    late ChangeLogger logger;
    final currentUser = CurrentUserService(
      appDatabase,
      UserRepository(appDatabase, () => logger),
      ConfigurationRepository(appDatabase),
    );
    await currentUser.initialize();
    logger = ChangeLogger(appDatabase, currentUser);
    return DataArchiveService(
      DataExportImportRepository(appDatabase),
    ).importArchiveMerge(
      zipPath: zipPath,
      merger: SyncArchiveService(appDatabase, logger),
    );
  }

  File docFile(String rel) => File(p.join(docs.path, rel));

  /// Makes the copy of [rel] fail: a directory holds the name of the part
  /// file it is written through.
  Future<void> blockCopyOf(String rel) =>
      Directory('${docFile(rel).path}.part').create(recursive: true);

  List<String> namesIn(String relDir) => Directory(
    p.join(docs.path, relDir),
  ).listSync().map((e) => p.basename(e.path)).toList()..sort();

  test('a merge copy that fails leaves nothing at the final name, and the '
      'other files are copied', () async {
    final zipPath = await writeZip({
      'documentation_files/blocked.jpg': utf8.encode('invented photo'),
      'documentation_files/note.txt': utf8.encode('invented note'),
    });
    await blockCopyOf('documentation_files/blocked.jpg');

    final report = await merge(zipPath);

    expect(report.filesCopied, 1);
    expect(
      report.warnings,
      contains(startsWith('Failed to copy documentation_files/blocked.jpg')),
    );
    expect(namesIn('documentation_files'), ['blocked.jpg.part', 'note.txt']);
    expect(
      await docFile('documentation_files/note.txt').readAsString(),
      'invented note',
    );
  });

  test('a replace copy that fails keeps the local file it would have '
      'replaced', () async {
    appDatabase = AppDatabase();
    await appDatabase.customSelect('SELECT 1').get();
    final local = docFile('cave_1/raster_1.png');
    await local.parent.create(recursive: true);
    await local.writeAsString('invented local map');
    final zipPath = await writeZip({
      'cave_1/raster_1.png': utf8.encode('invented archive map'),
    });
    await blockCopyOf('cave_1/raster_1.png');

    await expectLater(
      DataArchiveService(
        DataExportImportRepository(appDatabase),
      ).importArchiveReplace(
        zipPath: zipPath,
        silexgisTokens: InMemoryRefreshTokenStore(),
      ),
      throwsA(isA<FileSystemException>()),
    );

    expect(await local.readAsString(), 'invented local map');
    expect(namesIn('cave_1'), ['raster_1.png', 'raster_1.png.part']);
  });

  group('a merge import and a file that already exists locally', () {
    const rel = 'documentation_files/doc_1_photo.jpg';
    final whole = utf8.encode('invented photo, all of it');

    DocumentationFilesCompanion recordOf(int size) =>
        DocumentationFilesCompanion.insert(
          uuid: Uuid.v7(),
          title: 'Invented photo',
          fileName: rel,
          fileSize: size,
          fileType: 'image',
        );

    /// Merges an archive carrying [whole] at [rel] over a local file holding
    /// [local]. The archive's own record names [archiveSize], by default the
    /// size of its copy; [archiveRecord] false leaves the record out.
    Future<SyncImportReport> mergeOver(
      List<int> local, {
      DocumentationFilesCompanion? localRecord,
      bool archiveRecord = true,
      int? archiveSize,
    }) async {
      final file = docFile(rel);
      await file.parent.create(recursive: true);
      await file.writeAsBytes(local);
      return merge(
        await writeZip(
          {rel: whole},
          record: archiveRecord ? recordOf(archiveSize ?? whole.length) : null,
        ),
        localRecord: localRecord,
      );
    }

    test('replaces a shorter one, cut short by an earlier build, when the '
        "archive's record names the archive's size", () async {
      final report = await mergeOver(whole.sublist(0, 7));
      expect(report.filesCopied, 1);
      expect(await docFile(rel).readAsBytes(), whole);
    });

    test('keeps a shorter one when no record names the file', () async {
      final own = whole.sublist(0, 7);
      final report = await mergeOver(own, archiveRecord: false);
      expect(report.filesCopied, 0);
      expect(await docFile(rel).readAsBytes(), own);
    });

    test("keeps a shorter one when the record names another size than the "
        "archive's", () async {
      final own = whole.sublist(0, 7);
      final report = await mergeOver(own, archiveSize: whole.length + 3);
      expect(report.filesCopied, 0);
      expect(await docFile(rel).readAsBytes(), own);
    });

    test('keeps a shorter one whose size a record names', () async {
      final own = whole.sublist(0, 7);
      final report = await mergeOver(own, localRecord: recordOf(own.length));
      expect(report.filesCopied, 0);
      expect(await docFile(rel).readAsBytes(), own);
    });

    test(
      "keeps a longer one, as the archive's may be the cut-short copy",
      () async {
        final longer = [...whole, ...utf8.encode(' and more')];
        final report = await mergeOver(longer);
        expect(report.filesCopied, 0);
        expect(await docFile(rel).readAsBytes(), longer);
      },
    );

    test('keeps one of the same length', () async {
      final same = List<int>.filled(whole.length, 0x41);
      final report = await mergeOver(same);
      expect(report.filesCopied, 0);
      expect(await docFile(rel).readAsBytes(), same);
    });
  });
}
