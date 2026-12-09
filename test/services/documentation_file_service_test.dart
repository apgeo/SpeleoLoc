import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/documentation_file_service.dart';
import 'package:speleoloc/utils/clock.dart';

import '../support/documentation_file_service_fixture.dart';

/// A saved file takes its storage name and its row's creation time from the
/// injected clock, and its row is logged for sync.
void main() {
  final at = DateTime.utc(2026, 3, 4, 5, 6, 7);
  late Directory base;
  late AppDatabase db;
  late DocumentationFileService files;

  setUp(() async {
    base = await Directory.systemTemp.createTemp('speleoloc_doc_files_');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    files = await documentationFileServiceFor(db, base, clock: FakeClock(at));
  });

  tearDown(() async {
    await db.close();
    await base.delete(recursive: true);
  });

  test('two saves in the same instant get distinct names', () async {
    final a = await files.saveText(baseName: 'note.txt', content: 'one');
    final b = await files.saveText(baseName: 'note.txt', content: 'two');

    final ms = at.millisecondsSinceEpoch;
    expect(a.relativePath, 'documentation_files/doc_${ms}_note.txt');
    expect(b.relativePath, 'documentation_files/doc_${ms}_1_note.txt');
    expect(await File(a.absolutePath).readAsString(), 'one');
    expect(await File(b.absolutePath).readAsString(), 'two');
  });

  test('a recorded file is stamped by the clock, logged and found as a '
      'duplicate', () async {
    final saved = await files.saveText(
      baseName: 'note.txt',
      content: 'an invented field note',
    );

    final id = await files.insertRecord(title: 'Invented', savedFile: saved);

    final row = await (db.select(
      db.documentationFiles,
    )..where((d) => d.uuid.equalsValue(id))).getSingle();
    expect(row.createdAt, at.millisecondsSinceEpoch);
    expect(row.fileType, 'text_document');
    expect(row.fileHash, saved.fileHash);

    final log = await db.select(db.changeLog).get();
    expect(
      log.where(
        (e) => e.entityTable == 'documentation_files' && e.entityUuid == id,
      ),
      hasLength(1),
    );

    final dupes = await files.findDuplicates(
      fileSize: saved.fileSize,
      fileHash: saved.fileHash,
    );
    expect(dupes.map((d) => d.uuid), [id]);
  });

  test('a failed save removes only a copy no row records', () async {
    final loose = await files.saveText(baseName: 'a.txt', content: 'loose');
    final kept = await files.saveText(baseName: 'b.txt', content: 'kept');
    await files.insertRecord(title: 'Invented', savedFile: kept);

    await files.discardUnrecorded(loose);
    await files.discardUnrecorded(kept);

    expect(await File(loose.absolutePath).exists(), isFalse);
    expect(await File(kept.absolutePath).exists(), isTrue);
  });

  group('a file the database refuses', () {
    setUp(() async {
      await db.customStatement(
        'CREATE TEMP TRIGGER refuse_document BEFORE INSERT ON '
        "documentation_files BEGIN SELECT RAISE(ABORT, 'invented'); END",
      );
    });

    Future<List<String>> stored() async => [
      for (final f in (await files.getStorageFolder()).listSync())
        f.path.split(Platform.pathSeparator).last,
    ];

    test('written from bytes is removed again', () async {
      final saved = await files.saveText(
        baseName: 'note.txt',
        content: 'an invented field note',
      );

      await expectLater(
        files.insertRecord(title: 'Invented', savedFile: saved),
        throwsA(anything),
      );
      expect(await stored(), isEmpty);
    });

    test('copied from a file is removed, the original kept', () async {
      final source = await File(
        '${base.path}/recording.wav',
      ).writeAsString('invented audio');
      final saved = await files.saveExternalFile(source);

      await expectLater(
        files.insertRecord(title: 'Invented', savedFile: saved),
        throwsA(anything),
      );
      expect(await stored(), isEmpty);
      expect(await source.readAsString(), 'invented audio');
    });
  });

  test('a save leaves no part file beside the stored one', () async {
    final source = await File('${base.path}/photo.jpg').writeAsString('x');
    final copied = await files.saveExternalFile(source);
    final written = await files.saveText(baseName: 'n.txt', content: 'y');

    final names = [
      for (final f in (await files.getStorageFolder()).listSync())
        f.path.split(Platform.pathSeparator).last,
    ];
    expect(names, hasLength(2));
    expect(names, everyElement(isNot(endsWith('.part'))));
    expect(await File(copied.absolutePath).readAsString(), 'x');
    expect(await File(written.absolutePath).readAsString(), 'y');
  });
}
