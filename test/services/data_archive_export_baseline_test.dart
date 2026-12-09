import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/data_archive_service.dart';
import 'package:speleoloc/services/data_export_import_repository.dart';
import 'package:speleoloc/utils/clock.dart';

/// A "changes only" export takes the files changed since the last full
/// export. That point may move only once a full export has reached its
/// destination, and it is when the export started, not when it ended:
/// a file added while a long export runs belongs in the next one.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory out;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('speleoloc_baseline_');
    final docs = await Directory(p.join(tempDir.path, 'docs')).create();
    out = await Directory(p.join(tempDir.path, 'out')).create();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => docs.path,
        );
    appDatabase = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await appDatabase.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  final start = DateTime.utc(2026, 11, 28, 10);

  test('a full export moves the baseline only once it is delivered, to the '
      'moment it started collecting', () async {
    final clock = FakeClock(start);
    final repo = _SlowRepository(appDatabase, clock);
    final service = DataArchiveService(repo, clock: clock);

    final archive = await service.exportArchive(
      settings: const ExportSettings(),
      outputDir: out.path,
    );

    expect(File(archive.path).existsSync(), isTrue);
    expect(
      await repo.getLastExportTimestamp(),
      isNull,
      reason: 'the archive is not yet where the caver chose',
    );

    await service.recordDelivered(archive);

    expect(await repo.getLastExportTimestamp(), start.millisecondsSinceEpoch);
  });

  test('a changes-only export never moves the baseline', () async {
    final clock = FakeClock(start);
    final repo = _SlowRepository(appDatabase, clock);
    final service = DataArchiveService(repo, clock: clock);
    await repo.setLastExportTimestamp(1000);

    final archive = await service.exportArchive(
      settings: const ExportSettings(diffOnly: true),
      outputDir: out.path,
    );
    await service.recordDelivered(archive);

    expect(await repo.getLastExportTimestamp(), 1000);
  });
}

/// Lets time pass while the file lists are gathered, as a large export does.
class _SlowRepository extends DataExportImportRepository {
  _SlowRepository(super._db, this._clock);

  final FakeClock _clock;

  @override
  Future<List<String>> getDocumentationFilePaths({
    List<int>? caveIds,
    int? afterTimestamp,
  }) async {
    _clock.advance(const Duration(minutes: 5));
    return const [];
  }

  @override
  Future<List<String>> getRasterMapFilePaths({
    List<int>? caveIds,
    int? afterTimestamp,
  }) async {
    _clock.advance(const Duration(minutes: 5));
    return const [];
  }
}
