import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show BooleanExpressionOperators, Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/utils/clock.dart';

import '../support/sync_device.dart';

/// Renaming a document changes its title only, as an edit the change log
/// records and archive sync carries to a phone that holds the old title.
void main() {
  late FakeClock clock;
  late SyncTestDevice a;
  late Directory exchange;

  const relPath = 'documentation_files/doc_1_invented_photo.jpg';
  final bytes = utf8.encode('invented picture bytes');

  setUp(() async {
    clock = FakeClock(DateTime.utc(2026, 11, 28, 9));
    a = await SyncTestDevice.create(clock: clock);
    exchange = await Directory.systemTemp.createTemp('speleoloc_rename_');
  });
  tearDown(() async {
    await a.db.close();
    await exchange.delete(recursive: true);
    await a.assetsDir.delete(recursive: true);
  });

  Future<Uuid> seed(SyncTestDevice device) async {
    final id = Uuid.v7();
    final file = File('${device.assetsDir.path}/$relPath');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes);
    final now = clock.nowMs();
    await device.db
        .into(device.db.documentationFiles)
        .insert(
          DocumentationFilesCompanion.insert(
            uuid: id,
            title: 'Photo 2026-11-28T09:00:00',
            fileName: relPath,
            fileSize: bytes.length,
            fileType: 'photo',
          ).copyWith(
            fileHash: Value(sha256.convert(bytes).toString()),
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
    await device.logger.logInsert('documentation_files', id);
    return id;
  }

  Future<DocumentationFile> row(SyncTestDevice device, Uuid id) =>
      (device.db.select(
        device.db.documentationFiles,
      )..where((t) => t.uuid.equalsValue(id))).getSingle();

  Future<List<ChangeLogData>> updatesOf(Uuid id) =>
      (a.db.select(a.db.changeLog)..where(
            (t) =>
                t.entityUuid.equalsValue(id) &
                t.changeType.equals(ChangeType.update),
          ))
          .get();

  test('changes the title, stamps the edit and logs it', () async {
    final id = await seed(a);
    final before = await row(a, id);
    clock.advance(const Duration(minutes: 5));

    final changed = await a.documents.renameDocumentationFile(
      uuid: id,
      title: '  Junction from below  ',
    );

    expect(changed, isTrue);
    final after = await row(a, id);
    expect(after.title, 'Junction from below');
    expect(after.updatedAt, clock.nowMs());
    expect(after.updatedAt, greaterThan(before.updatedAt!));
    expect(after.lastModifiedByUserUuid, a.author);
    // The file itself is left alone.
    expect(after.fileName, before.fileName);
    expect(after.fileHash, before.fileHash);
    expect(after.fileSize, before.fileSize);
    expect(await File('${a.assetsDir.path}/$relPath').readAsBytes(), bytes);

    final updates = await updatesOf(id);
    expect(updates, hasLength(1));
    expect(updates.single.entityTable, 'documentation_files');
    final fields = await (a.db.select(
      a.db.changeLogField,
    )..where((t) => t.changeUuid.equalsValue(updates.single.uuid))).get();
    expect(fields.map((f) => f.fieldName), ['title']);
  });

  test('the same title again writes nothing', () async {
    final id = await seed(a);
    final before = await row(a, id);
    clock.advance(const Duration(minutes: 5));

    final changed = await a.documents.renameDocumentationFile(
      uuid: id,
      title: ' ${before.title} ',
    );

    expect(changed, isFalse);
    expect((await row(a, id)).updatedAt, before.updatedAt);
    expect(await updatesOf(id), isEmpty);
  });

  test(
    'an empty or overlong title is refused and nothing is written',
    () async {
      final id = await seed(a);
      final before = await row(a, id);

      for (final title in [
        '   ',
        'x' * (IDocumentationRepository.maxTitleLength + 1),
      ]) {
        await expectLater(
          a.documents.renameDocumentationFile(uuid: id, title: title),
          throwsArgumentError,
        );
      }
      expect((await row(a, id)).title, before.title);
      expect(await updatesOf(id), isEmpty);
    },
  );

  test('a document that is gone is not renamed', () async {
    expect(
      await a.documents.renameDocumentationFile(
        uuid: Uuid.v7(),
        title: 'Nothing here',
      ),
      isFalse,
    );
  });

  test('the new title reaches a phone that holds the old one', () async {
    final b = await SyncTestDevice.create(clock: clock);
    addTearDown(() async {
      await b.db.close();
      await b.assetsDir.delete(recursive: true);
    });
    Future<void> send(String name) async {
      final zip = await a.sync.exportToZip(
        exchange.path,
        filenameHint: name,
        includeDocumentationFiles: true,
        includeRasterMaps: false,
      );
      await b.sync.importFromZip(zip.path);
    }

    final id = await seed(a);
    await send('first');
    expect((await row(b, id)).title, 'Photo 2026-11-28T09:00:00');

    clock.advance(const Duration(minutes: 5));
    await a.documents.renameDocumentationFile(
      uuid: id,
      title: 'Junction from below',
    );
    await send('second');

    final onB = await row(b, id);
    expect(onB.title, 'Junction from below');
    expect(onB.fileName, relPath);
  });
}
