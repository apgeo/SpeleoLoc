import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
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
import 'package:speleoloc/utils/documentation_file_helper.dart';

/// A bulk import copies each picked file into app storage before recording
/// it; a file the database then refuses must not leave its copy behind.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late AppDatabase db;
  late CaveDocumentImportService service;
  late DocumentationGeofeatureLink link;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cave_doc_import_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => p.join(dir.path, 'docs'),
        );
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
    service = CaveDocumentImportService(
      DocumentationRepository(db, loggerRef, currentUser),
      loggerRef,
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
    final folder = await DocumentationFileHelper.getStorageFolder();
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
}
