import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_document_import_service.dart';
import 'package:speleoloc/services/cave_repository.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/documentation_repository.dart';
import 'package:speleoloc/services/user_repository.dart';
import 'package:speleoloc/services/documentation_file_service.dart';
import 'package:speleoloc/services/storage/document_import_source.dart';

import '../support/documentation_file_service_fixture.dart';

/// A bulk import copies each picked file into app storage before recording
/// it; a file the database then refuses must not leave its copy behind.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late AppDatabase db;
  late DocumentationFileService files;
  late CaveDocumentImportService service;
  late DocumentationGeofeatureLink link;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cave_doc_import_');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    late ChangeLogger loggerRef;
    final users = UserRepository(db, () => loggerRef);
    final currentUser = CurrentUserService(
      db,
      users,
      ConfigurationRepository(db),
    );
    await currentUser.initialize();
    loggerRef = ChangeLogger(db, currentUser);
    files = await documentationFileServiceFor(
      db,
      Directory(p.join(dir.path, 'docs')),
    );
    service = CaveDocumentImportService(
      DocumentationRepository(db, loggerRef, currentUser),
      loggerRef,
      files,
    );
    final cave = await CaveRepository(
      db,
      currentUser,
      loggerRef,
    ).addCave('Invented Cave');
    link = DocumentationGeofeatureLink(
      type: GeofeatureType.cave,
      geofeatureUuid: cave,
    );
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<List<String>> stored() async {
    final folder = await files.getStorageFolder();
    return [for (final f in folder.listSync()) p.basename(f.path)];
  }

  test('a file the database refuses leaves no copy in storage', () async {
    final source = await File(
      p.join(dir.path, 'note.txt'),
    ).writeAsString('an invented field note');
    await db.customStatement(
      'CREATE TEMP TRIGGER refuse_document BEFORE INSERT ON '
      "documentation_files BEGIN SELECT RAISE(ABORT, 'invented'); END",
    );

    final outcome = await service.importFilesToGeofeature(
      link: link,
      files: [source],
      compressImages: false,
    );

    expect(outcome.failed, 1);
    expect(await stored(), isEmpty);
    expect(await source.exists(), isTrue, reason: 'the original stays');
  });

  test('a file that is recorded keeps its copy', () async {
    final source = await File(
      p.join(dir.path, 'note.txt'),
    ).writeAsString('an invented field note');

    final outcome = await service.importFilesToGeofeature(
      link: link,
      files: [source],
      compressImages: false,
    );

    expect(outcome.imported, 1);
    expect(await stored(), hasLength(1));
  });

  group('sources materialized into a temp folder', () {
    test('holds one temporary copy at a time and removes each', () async {
      final tempDir = await Directory(p.join(dir.path, 'tmp')).create();
      final seenBeforeCopy = <List<String>>[];
      final sources = [
        for (final name in ['a.txt', 'b.txt', 'c.txt'])
          _CopyingSource(name, 'invented $name', tempDir, seenBeforeCopy),
      ];

      final outcome = await service.importSourcesToGeofeature(
        link: link,
        sources: sources,
        tempDir: tempDir,
        compressImages: false,
      );

      expect(outcome.imported, 3);
      expect(seenBeforeCopy, everyElement(isEmpty));
      expect(tempDir.listSync(), isEmpty);
      expect(await stored(), hasLength(3));
    });

    test('a source that cannot be read counts as failed', () async {
      final tempDir = await Directory(p.join(dir.path, 'tmp')).create();
      var done = 0;

      final outcome = await service.importSourcesToGeofeature(
        link: link,
        sources: [
          _FailingSource('broken.txt'),
          _CopyingSource('ok.txt', 'invented', tempDir, []),
        ],
        tempDir: tempDir,
        compressImages: false,
        onFileDone: () => done++,
      );

      expect(outcome.failed, 1);
      expect(outcome.imported, 1);
      expect(outcome.files.first.sourcePath, 'broken.txt');
      expect(done, 2);
    });

    test('a source that is already local is never removed', () async {
      final tempDir = await Directory(p.join(dir.path, 'tmp')).create();
      final original = await File(
        p.join(dir.path, 'original.txt'),
      ).writeAsString('an invented field note');

      await service.importSourcesToGeofeature(
        link: link,
        sources: [_InPlaceSource(original)],
        tempDir: tempDir,
        compressImages: false,
      );

      expect(await original.exists(), isTrue);
    });
  });
}

/// Stands in for a SAF document: copies itself into the temp folder, and
/// records what that folder already held at the moment it was asked to.
class _CopyingSource implements ImportableFile {
  _CopyingSource(this.name, this._content, this._tempDir, this._seen);

  @override
  final String name;
  final String _content;
  final Directory _tempDir;
  final List<List<String>> _seen;

  @override
  Future<File> materialize(Directory tempDir) async {
    expect(tempDir.path, _tempDir.path);
    _seen.add([for (final f in tempDir.listSync()) p.basename(f.path)]);
    return File(p.join(tempDir.path, name)).writeAsString(_content);
  }
}

class _FailingSource implements ImportableFile {
  _FailingSource(this.name);

  @override
  final String name;

  @override
  Future<File> materialize(Directory tempDir) =>
      Future.error(const FileSystemException('invented read failure'));
}

class _InPlaceSource implements ImportableFile {
  _InPlaceSource(this._file);

  final File _file;

  @override
  String get name => p.basename(_file.path);

  @override
  Future<File> materialize(Directory tempDir) async => _file;
}
