import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_copy_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_survey_model_copies.dart';
import 'package:speleoloc/services/user_repository.dart';

/// A server copy's file goes with its row, but never while another record
/// still names it, and a file that cannot be removed never fails the sync.
/// Every file and row here is invented.
void main() {
  late Directory base;
  late AppDatabase db;
  late SilexgisSurveyModelCopies copies;
  final caveId = Uuid.v7();

  setUp(() async {
    base = await Directory.systemTemp.createTemp('silexgis_model_copies_');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    late ChangeLogger loggerRef;
    final currentUser = CurrentUserService(
      db,
      UserRepository(db, () => loggerRef),
      ConfigurationRepository(db),
    );
    await currentUser.initialize();
    final logger = loggerRef = ChangeLogger(db, currentUser);
    copies = SilexgisSurveyModelCopies(
      db: db,
      logger: logger,
      copies: SilexgisFileCopyRepository(db),
      baseDir: () async => base,
    );
    await db.into(db.caves).insert(Cave(uuid: caveId, title: 'Invented'));
  });
  tearDown(() async {
    await db.close();
    await base.delete(recursive: true);
  });

  File stored(String name) => File('${base.path}/$name');

  Future<Uuid> hold(String name) async {
    final id = Uuid.v7();
    await stored(name).create(recursive: true);
    await stored(name).writeAsBytes(const <int>[1, 2, 3]);
    await copies.store(
      documentUuid: id,
      caveUuid: caveId,
      title: 'model.lox',
      relativePath: name,
      sizeBytes: 3,
      sha256: 'invented',
    );
    return id;
  }

  Future<void> addMapNaming(String name) => db
      .into(db.rasterMaps)
      .insert(
        RasterMapsCompanion.insert(
          uuid: Uuid.v7(),
          title: 'Map',
          mapType: 'plane view',
          fileName: name,
          caveUuid: caveId,
        ),
      );

  test('removing a copy removes its file', () async {
    final id = await hold('documentation_files/m_1.lox');

    await copies.remove(id);

    expect(stored('documentation_files/m_1.lox').existsSync(), isFalse);
  });

  test('a file another documentation row names stays', () async {
    final id = await hold('documentation_files/m_2.lox');
    await db
        .into(db.documentationFiles)
        .insert(
          DocumentationFilesCompanion.insert(
            uuid: Uuid.v7(),
            title: 'Same file, other record',
            fileName: 'documentation_files/m_2.lox',
            fileSize: 3,
            fileType: 'survey_model',
          ),
        );

    await copies.remove(id);

    expect(stored('documentation_files/m_2.lox').existsSync(), isTrue);
  });

  test('a file a raster map names stays', () async {
    final id = await hold('documentation_files/m_3.lox');
    await addMapNaming('documentation_files/m_3.lox');

    await copies.remove(id);

    expect(stored('documentation_files/m_3.lox').existsSync(), isTrue);
  });

  test('a replaced file stays while another record names it', () async {
    final id = await hold('documentation_files/m_4.lox');
    await addMapNaming('documentation_files/m_4.lox');

    await copies.store(
      documentUuid: id,
      caveUuid: caveId,
      title: 'model.lox',
      relativePath: 'documentation_files/m_4b.lox',
      sizeBytes: 3,
      sha256: 'invented-2',
    );

    expect(stored('documentation_files/m_4.lox').existsSync(), isTrue);
  });

  test('a file that cannot be removed does not throw', () async {
    final id = await hold('documentation_files/m_5.lox');
    // A non-empty directory under the file's name: a plain file delete of it
    // fails.
    stored('documentation_files/m_5.lox').deleteSync();
    Directory(
      '${base.path}/documentation_files/m_5.lox/inner',
    ).createSync(recursive: true);

    await expectLater(copies.remove(id), completes);

    expect(
      await (db.select(
        db.documentationFiles,
      )..where((t) => t.uuid.equalsValue(id))).getSingleOrNull(),
      isNull,
    );
  });

  test('a name that leaves the documents folder is left alone', () async {
    final outside = await Directory.systemTemp.createTemp('outside_');
    addTearDown(() => outside.delete(recursive: true));
    final victim = File('${outside.path}/victim.lox')..writeAsBytesSync([1]);
    final id = await hold('documentation_files/m_6.lox');
    await (db.update(db.documentationFiles)
          ..where((t) => t.uuid.equalsValue(id)))
        .write(DocumentationFilesCompanion(fileName: Value(victim.path)));

    await expectLater(copies.remove(id), completes);

    expect(victim.existsSync(), isTrue);
  });
}
