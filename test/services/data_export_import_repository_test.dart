import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/data_export_import_repository.dart';

/// A diff export carries the documentation files and raster map images that
/// changed since the last full export: added ones, and ones edited
/// afterwards. Every row here is invented.
void main() {
  late AppDatabase db;
  late DataExportImportRepository repo;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = DataExportImportRepository(db);
  });
  tearDown(() => db.close());

  Future<void> document(String name, {required int created, int? updated}) => db
      .into(db.documentationFiles)
      .insert(
        DocumentationFilesCompanion.insert(
          uuid: Uuid.v7(),
          title: name,
          fileName: 'documentation_files/$name',
          fileSize: 1,
          fileType: 'text_document',
        ).copyWith(createdAt: Value(created), updatedAt: Value(updated)),
      );

  test('files added or edited after the baseline are in the diff', () async {
    await document('old.txt', created: 100);
    await document('added.txt', created: 300);
    await document('edited.txt', created: 100, updated: 300);

    final paths = await repo.getDocumentationFilePaths(afterTimestamp: 200);

    expect(
      paths,
      unorderedEquals(<String>[
        'documentation_files/added.txt',
        'documentation_files/edited.txt',
      ]),
    );
  });

  test('raster maps added or edited after the baseline are in the diff, '
      'deleted ones are not', () async {
    final cave = Uuid.v7();
    await db
        .into(db.caves)
        .insert(CavesCompanion.insert(uuid: cave, title: 'Invented cave'));
    Future<void> map(
      String name, {
      required int created,
      int? updated,
      int? deleted,
    }) => db
        .into(db.rasterMaps)
        .insert(
          RasterMapsCompanion.insert(
            uuid: Uuid.v7(),
            title: name,
            mapType: 'plane view',
            fileName: 'raster_maps/$name',
            caveUuid: cave,
          ).copyWith(
            createdAt: Value(created),
            updatedAt: Value(updated),
            deletedAt: Value(deleted),
          ),
        );
    await map('old.png', created: 100);
    await map('touched_before.png', created: 100, updated: 150);
    await map('added.png', created: 300);
    await map('edited.png', created: 100, updated: 300);
    await map('gone.png', created: 100, updated: 300, deleted: 300);

    final paths = await repo.getRasterMapFilePaths(afterTimestamp: 200);

    expect(
      paths,
      unorderedEquals(<String>[
        'raster_maps/added.png',
        'raster_maps/edited.png',
      ]),
    );
  });
}
