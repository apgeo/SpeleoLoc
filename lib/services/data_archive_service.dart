import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Variable;
import 'package:path_provider/path_provider.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/data_export_import_repository.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile_repository.dart';
import 'package:speleoloc/services/device_preferences_carry_over.dart';
import 'package:speleoloc/services/database_restore_helper.dart';
import 'package:speleoloc/services/database_swap/live_database_swap.dart';
import 'package:speleoloc/services/storage/database_file_export_service.dart';

import 'package:speleoloc/services/archive/archive_extraction.dart';
import 'package:speleoloc/services/archive/archive_models.dart';
import 'package:speleoloc/services/archive/cut_short_file.dart';
import 'package:speleoloc/services/archive/selected_caves_database.dart';
import 'package:speleoloc/services/archive/zip_file_writer.dart';
import 'package:speleoloc/services/sync/sync_archive_service.dart';
import 'package:speleoloc/services/user_identity/user_handover.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/clock.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/contained_path.dart';
import 'package:speleoloc/utils/file_name_text.dart';
import 'package:speleoloc/utils/part_file_write.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_auth_service.dart';
import 'package:speleoloc/services/silexgis/silexgis_sign_in_carry_over.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_auth_registry.dart';
// Re-export so existing callers (e.g. UI code, tests) that import models
// via data_archive_service.dart keep working now that they live in their own
// file.
export 'package:speleoloc/services/archive/archive_models.dart';

// =============================================================================
//  Service
// =============================================================================

/// Orchestrates full-data export (zip) and import (replace / merge-sync).
///
/// Delegates raw DB access to [DataExportImportRepository] and receives
/// conflict-resolution decisions via UI callbacks.
class DataArchiveService {
  final DataExportImportRepository _repo;
  final Clock _clock;
  final LiveDatabaseSwap _databaseSwap;
  final DatabaseFileExportService _snapshots;
  static const _selectedCaves = SelectedCavesDatabaseWriter();
  final _log = AppLogger.of('DataArchiveService');

  /// Pass the app's [databaseSwap] (from its provider) wherever a replace
  /// import can run, so the import is refused while a sync run is active.
  DataArchiveService(
    this._repo, {
    Clock clock = const SystemClock(),
    LiveDatabaseSwap? databaseSwap,
    DatabaseFileExportService snapshots = const DatabaseFileExportService(),
  }) : _clock = clock,
       _databaseSwap = databaseSwap ?? LiveDatabaseSwap(),
       _snapshots = snapshots;

  // ---------------------------------------------------------------------------
  //  EXPORT
  // ---------------------------------------------------------------------------

  /// Creates a zip archive at [outputDir] and returns where it was written.
  ///
  /// The "changes only" baseline is not moved here: the archive may still
  /// have to be copied to where the caver chose, and that can be cancelled
  /// or fail. Pass the result to [recordDelivered] once it is there.
  ///
  /// Pass [profileRepository] when [ExportSettings.includeFtpPasswords] is
  /// true — the method reads each profile's password from the OS keystore and
  /// stores them in `ftp_credentials.json` inside the archive.
  ///
  /// With [ExportSettings.caveIds] the archive holds those caves only, in a
  /// database under a name of its own: see [selectedCavesDatabaseFileName].
  Future<ExportedArchive> exportArchive({
    required ExportSettings settings,
    required String outputDir,
    ProgressCallback? onProgress,
    FtpProfileRepository? profileRepository,
  }) async {
    onProgress?.call('Preparing export...');

    // Taken before anything is collected: a file added while the archive
    // is built may be missing from it, so the next "changes only" export
    // must still count it as new.
    final startedAtMs = _clock.nowMs();
    final docsDir = await getApplicationDocumentsDirectory();
    final entries = <ZipEntrySource>[];
    final workDir = await Directory.systemTemp.createTemp('speleo_loc_export_');
    try {
      // 1. Snapshot the database through its connection: drift writes from
      // its own isolate, and a plain copy of the file can catch a commit
      // half-way.
      final snapshot = File('${workDir.path}/$databaseFileName');
      await _snapshots.writeSnapshot(appDatabase, snapshot);

      if (settings.caveIds case final caves?) {
        final selected = File('${workDir.path}/$selectedCavesDatabaseFileName');
        final content = await _selectedCaves.write(
          snapshot: snapshot,
          caves: caves,
          target: selected,
        );
        entries.add(
          ZipEntrySource.file(selectedCavesDatabaseFileName, selected.path),
        );
        return ExportedArchive(
          path: await _writeSelectedCaves(
            settings: settings,
            outputDir: outputDir,
            docsDir: docsDir,
            entries: entries,
            content: content,
            onProgress: onProgress,
          ),
          leftOutTrips: content.leftOutTrips,
          leftOutDocuments: content.leftOutDocuments,
        );
      }
      entries.add(ZipEntrySource.file(databaseFileName, snapshot.path));

      final path = await _writeExport(
        settings: settings,
        outputDir: outputDir,
        docsDir: docsDir,
        entries: entries,
        onProgress: onProgress,
        profileRepository: profileRepository,
      );
      return ExportedArchive(
        path: path,
        baselineMs: settings.diffOnly ? null : startedAtMs,
      );
    } finally {
      try {
        await workDir.delete(recursive: true);
      } catch (e, st) {
        _log.fine('best-effort export work dir delete failed', e, st);
      }
    }
  }

  /// Writes the archive of selected caves. Its files are those the records
  /// that went in name, so no other cave's file can come along.
  Future<String> _writeSelectedCaves({
    required ExportSettings settings,
    required String outputDir,
    required Directory docsDir,
    required List<ZipEntrySource> entries,
    required SelectedCavesContent content,
    ProgressCallback? onProgress,
  }) async {
    if (settings.includeDocumentationFiles) {
      _addFileEntries(entries, docsDir.path, content.documentFiles);
    }
    if (settings.includeRasterMaps) {
      _addFileEntries(entries, docsDir.path, content.mapFiles);
    }
    return _writeArchive(
      outputDir: outputDir,
      nameSuffix: '_selected',
      entries: entries,
      manifest: {
        'version': 1,
        'exportedAt': _clock.nowMs(),
        'isDiff': false,
        'includesDocumentationFiles': settings.includeDocumentationFiles,
        'includesRasterMaps': settings.includeRasterMaps,
        _manifestCaveIds: [for (final cave in content.caves) '$cave'],
        'includesFtpPasswords': false,
      },
      onProgress: onProgress,
    );
  }

  Future<String> _writeExport({
    required ExportSettings settings,
    required String outputDir,
    required Directory docsDir,
    required List<ZipEntrySource> entries,
    ProgressCallback? onProgress,
    FtpProfileRepository? profileRepository,
  }) async {
    // Determine diff-baseline timestamp.
    int? afterTimestamp;
    if (settings.diffOnly) {
      afterTimestamp = await _repo.getLastExportTimestamp();
    }

    // 2. Documentation files.
    if (settings.includeDocumentationFiles) {
      onProgress?.call('Adding documentation files...');
      final paths = await _repo.getDocumentationFilePaths(
        afterTimestamp: afterTimestamp,
      );
      _addFileEntries(entries, docsDir.path, paths);
    }

    // 3. Raster-map images.
    if (settings.includeRasterMaps) {
      onProgress?.call('Adding raster map images...');
      final paths = await _repo.getRasterMapFilePaths(
        afterTimestamp: afterTimestamp,
      );
      _addFileEntries(entries, docsDir.path, paths);
    }

    // 4. FTP credentials (optional, feature-flag guarded).
    if (settings.includeFtpPasswords && profileRepository != null) {
      onProgress?.call('Adding FTP credentials...');
      final profiles = await profileRepository.list();
      final credentials = <Map<String, dynamic>>[];
      for (final profile in profiles) {
        final password = await profileRepository.readPassword(
          profile.profileUuid,
        );
        credentials.add({...profile.toJson(), 'password': password ?? ''});
      }
      entries.add(
        ZipEntrySource.bytes(
          'ftp_credentials.json',
          utf8.encode(jsonEncode(credentials)),
        ),
      );
    }

    return _writeArchive(
      outputDir: outputDir,
      nameSuffix: settings.diffOnly ? '_diff' : '',
      entries: entries,
      manifest: {
        'version': 1,
        'exportedAt': _clock.nowMs(),
        'isDiff': settings.diffOnly,
        'includesDocumentationFiles': settings.includeDocumentationFiles,
        'includesRasterMaps': settings.includeRasterMaps,
        _manifestCaveIds: null,
        'includesFtpPasswords': settings.includeFtpPasswords,
      },
      onProgress: onProgress,
    );
  }

  /// Zips [entries] and [manifest] into [outputDir] under a name that says
  /// when the archive was made.
  Future<String> _writeArchive({
    required String outputDir,
    required String nameSuffix,
    required List<ZipEntrySource> entries,
    required Map<String, Object?> manifest,
    ProgressCallback? onProgress,
  }) async {
    entries.add(
      ZipEntrySource.bytes(_manifestName, utf8.encode(jsonEncode(manifest))),
    );

    onProgress?.call('Creating archive...');

    final ts = fileNameTimestamp(_clock.now());
    final fileName = 'speleo_loc_$ts$nameSuffix.zip';
    final outputPath = '$outputDir/$fileName';

    try {
      await writeZipFile(outputPath, entries);
    } catch (_) {
      // A half-written zip must not be offered as an export.
      try {
        await File(outputPath).delete();
      } on FileSystemException catch (e, st) {
        _log.fine('could not delete partial export $outputPath', e, st);
      }
      rethrow;
    }

    return outputPath;
  }

  /// Makes [archive] the baseline of later "changes only" exports, when it
  /// is a full export; call once it has reached the caver's destination.
  Future<void> recordDelivered(ExportedArchive archive) async {
    final baseline = archive.baselineMs;
    if (baseline != null) await _repo.setLastExportTimestamp(baseline);
  }

  // ---------------------------------------------------------------------------
  //  IMPORT – WHAT THE ARCHIVE HOLDS
  // ---------------------------------------------------------------------------

  static const _manifestName = 'manifest.json';

  /// The caves an archive is limited to; null, or absent, for all of them.
  static const _manifestCaveIds = 'caveIds';

  /// The archive's own entries, which are never copied as media files.
  static const _ownEntries = <String>{
    databaseFileName,
    selectedCavesDatabaseFileName,
    _manifestName,
    'ftp_credentials.json',
  };

  /// How many caves the archive at [zipPath] is limited to, or null when it
  /// is a whole export. An archive of selected caves can only be merged.
  Future<int?> selectedCaveCount(String zipPath) async {
    final zip = await readZipEntries(zipPath, {_manifestName});
    final caves = _manifestCaves(zip.contents[_manifestName]);
    if (caves != null) return caves.length;
    return zip.fileNames.contains(selectedCavesDatabaseFileName) ? 0 : null;
  }

  /// The cave list of a manifest; null when it has none or cannot be read.
  List<Object?>? _manifestCaves(List<int>? manifest) {
    if (manifest == null) return null;
    try {
      final json = jsonDecode(utf8.decode(manifest));
      if (json is Map<String, Object?>) {
        if (json[_manifestCaveIds] case final List<Object?> caves) {
          return caves;
        }
      }
    } on FormatException catch (e, st) {
      _log.warning('archive manifest cannot be read', e, st);
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  //  IMPORT – REPLACE
  // ---------------------------------------------------------------------------

  /// Replaces the entire local database and files with the archive contents.
  ///
  /// The archive's database is checked before anything local is touched,
  /// and when it fails to open or any later step throws, the previous
  /// database is put back and stays open; see [LiveDatabaseSwap]. Files the
  /// archive carries are copied over local ones of the same name and are not
  /// put back.
  ///
  /// The caller must restart the app after a successful import. Pass
  /// [adoptFtpProfiles] when the archive is the caver's own data rather than
  /// a sample: see [DevicePreferencesCarryOver.applyTo].
  ///
  /// Throws [SelectedCavesArchiveException], changing nothing, for an
  /// archive of selected caves: every other cave here would be lost.
  Future<void> importArchiveReplace({
    required String zipPath,
    required SilexgisRefreshTokenStore silexgisTokens,
    SilexgisAuthRegistry? silexgisSignInRegistry,
    ForgetFtpProfileSecrets? adoptFtpProfiles,
    ProgressCallback? onProgress,
  }) async {
    _databaseSwap.ensureNoSyncRunning();
    if (await selectedCaveCount(zipPath) != null) {
      throw const SelectedCavesArchiveException();
    }
    onProgress?.call('Extracting archive...');
    final (tempDir, _, failed) = await _extractZip(zipPath);

    try {
      final importedDbFile = File('${tempDir.path}/speleo_loc.sqlite');
      if (!await importedDbFile.exists()) {
        throw Exception('No database found in archive');
      }

      // Preserve the device-local identity so the restored database keeps
      // this device's UUID (the archive may carry a different device's UUID).
      // This behaviour can be disabled via the archive import/export config
      // flag `copy_device_uuid_from_archive_on_import`.
      final savedDeviceUuid = await _readConfigValue('device_uuid');
      final importExportCfgRaw = await _readConfigValue(
        'archive_sync_import_export_config',
      );
      final copyUuidFromArchive = copiesDeviceUuidFromArchive(
        importExportCfgRaw,
      );
      final userHandover = await UserHandoverStore(appDatabase).capture();
      final devicePreferences = await DevicePreferencesCarryOver.capture(
        appDatabase,
      );
      final silexgisSignIns = await SilexgisSignInCarryOver.capture(
        appDatabase,
        silexgisTokens,
      );

      final docsDir = await getApplicationDocumentsDirectory();
      onProgress?.call('Replacing database...');
      await _databaseSwap.replaceWith(
        importedDbFile,
        beforeInstall: (db) async {
          DatabaseRestoreHelper.logMigrationIfAny(
            source: 'archive-import-replace',
          );

          // Restore device identity unless the flag says to adopt the
          // archive's.
          if (!copyUuidFromArchive && savedDeviceUuid != null) {
            await _writeConfigValue(db, 'device_uuid', savedDeviceUuid);
          }
          await UserHandoverStore(db).handOver(userHandover);
          await devicePreferences.applyTo(
            db,
            adoptFtpProfiles: adoptFtpProfiles,
          );
        },
        afterOpen: (db) async {
          // Copy all other files (documentation files, raster maps).
          onProgress?.call('Copying files...');
          await _copyAllExtractedFiles(tempDir, docsDir, failed);

          // Restore FTP passwords from the archive's ftp_credentials.json
          // into the OS keystore (flutter_secure_storage). This must run
          // after the DB is re-opened so FtpProfileRepository can write to it.
          await _restoreFtpCredentialsIfAllowed(
            db,
            tempDir.path,
            onProgress: onProgress,
          );

          // Last: the sign-ins it drops live in the keystore, which a failed
          // swap does not put back, so a step failing after it would leave
          // the restored profiles signed out.
          await silexgisSignIns.applyTo(
            db,
            silexgisTokens,
            signIns: silexgisSignInRegistry,
          );
        },
      );
    } finally {
      try {
        await tempDir.delete(recursive: true);
      } catch (e, st) {
        _log.fine('best-effort tempDir delete failed: ${tempDir.path}', e, st);
      }
    }
  }

  // ---------------------------------------------------------------------------
  //  IMPORT – MERGE
  // ---------------------------------------------------------------------------

  /// Merges the archive into the existing database through [merger], the
  /// same last-writer-wins merge FTP and file sync use, so rows are matched by
  /// uuid and deletes recorded in the archive's change log are applied.
  /// [conflictResolver] is asked whenever an incoming row would change a
  /// local one; files are copied only where none exists locally, or where
  /// the local one is shorter than the archive's and a merged record names
  /// the archive's size, so it was cut short.
  Future<SyncImportReport> importArchiveMerge({
    required String zipPath,
    required SyncArchiveService merger,
    ConflictResolver? conflictResolver,
    ProgressCallback? onProgress,
  }) async {
    onProgress?.call('Extracting archive...');
    final (tempDir, unwritten, failed) = await _extractZip(zipPath);

    try {
      final selectedCaves = File(
        '${tempDir.path}/$selectedCavesDatabaseFileName',
      );
      final importedDb = await selectedCaves.exists()
          ? selectedCaves
          : File('${tempDir.path}/$databaseFileName');
      if (!await importedDb.exists()) {
        throw Exception('No database found in archive');
      }

      onProgress?.call('Merging data...');
      final report = await merger.importFromDatabaseFile(
        importedDb,
        conflictResolver: conflictResolver,
      );

      onProgress?.call('Copying files...');
      report.warnings.addAll(unwritten);
      final filesCopied = await _copyNewFiles(
        tempDir.path,
        report.warnings,
        failed,
      );

      await _restoreFtpCredentialsIfAllowed(
        appDatabase,
        tempDir.path,
        onProgress: onProgress,
      );

      return report.copyWith(filesCopied: filesCopied);
    } finally {
      try {
        await tempDir.delete(recursive: true);
      } catch (e, st) {
        _log.fine('best-effort tempDir delete failed: ${tempDir.path}', e, st);
      }
    }
  }

  // ---------------------------------------------------------------------------
  //  File helpers
  // ---------------------------------------------------------------------------

  /// Adds the files at [relativePaths] (relative to [baseDir]) to
  /// [entries]; a file that no longer exists is left out when the zip is
  /// written.
  void _addFileEntries(
    List<ZipEntrySource> entries,
    String baseDir,
    List<String> relativePaths,
  ) {
    for (final relPath in relativePaths) {
      final path = containedDocumentsPath(baseDir, relPath);
      if (path == null) {
        _log.warning(
          'not exporting a file outside the documents folder: $relPath',
        );
        continue;
      }
      entries.add(ZipEntrySource.file(relPath, path));
    }
  }

  /// Extract zip to a new temporary directory. Also returns a warning for
  /// each entry that could not be written there, and those entries' names;
  /// the import goes on without them.
  Future<(Directory, List<String>, Set<String>)> _extractZip(
    String zipPath,
  ) async {
    final tempDir = await Directory.systemTemp.createTemp('speleo_loc_import_');
    final unwritten = <String>[];
    final failed = <String>{};
    try {
      final extraction = await extractZipFileInto(zipPath, tempDir.path);
      for (final name in extraction.outside) {
        _log.warning('skipping archive entry outside the import folder: $name');
      }
      for (final MapEntry(key: name, value: error)
          in extraction.failures.entries) {
        _log.warning('could not extract archive entry $name: $error');
        unwritten.add('Skipped $name: $error');
        failed.add(name);
      }
    } catch (_) {
      await tempDir.delete(recursive: true);
      rethrow;
    }
    return (tempDir, unwritten, failed);
  }

  /// Copy all extracted files (except DB & manifest) into [docsDir],
  /// overwriting existing files. An entry named in [failed] is never copied:
  /// whatever its failed write left behind would replace a whole local file.
  /// Each copy goes through [copyThroughPart], so one cut short leaves the
  /// local file as it was rather than a truncated one under its name.
  Future<void> _copyAllExtractedFiles(
    Directory extractDir,
    Directory docsDir,
    Set<String> failed,
  ) async {
    await for (final entity in extractDir.list(recursive: true)) {
      if (entity is File) {
        final relPath = entity.path
            .substring(extractDir.path.length + 1)
            .replaceAll('\\', '/');
        if (_ownEntries.contains(relPath) || failed.contains(relPath)) {
          continue;
        }
        final destPath = containedDocumentsPath(docsDir.path, relPath);
        if (destPath == null) {
          _log.warning('not restoring a file named as the database: $relPath');
          continue;
        }
        final dest = File(destPath);
        await dest.parent.create(recursive: true);
        await copyThroughPart(entity, dest);
      }
    }
  }

  /// Copy only files that don't yet exist locally (for merge-import), or
  /// whose local copy was cut short; see [_isCutShort]. An
  /// entry named in [failed] is never copied, as in [_copyAllExtractedFiles].
  Future<int> _copyNewFiles(
    String extractDir,
    List<String> warnings,
    Set<String> failed,
  ) async {
    final docsDir = await getApplicationDocumentsDirectory();
    int copied = 0;

    final dir = Directory(extractDir);
    await for (final entity in dir.list(recursive: true)) {
      if (entity is File) {
        final relPath = entity.path
            .substring(extractDir.length + 1)
            .replaceAll('\\', '/');
        if (_ownEntries.contains(relPath) || failed.contains(relPath)) {
          continue;
        }
        final destPath = containedDocumentsPath(docsDir.path, relPath);
        if (destPath == null) {
          warnings.add('Skipped $relPath: named as the database');
          continue;
        }
        final dest = File(destPath);
        if (!await dest.exists() || await _isCutShort(dest, entity, relPath)) {
          try {
            await dest.parent.create(recursive: true);
            await copyThroughPart(entity, dest);
            copied++;
          } catch (e) {
            warnings.add('Failed to copy $relPath: $e');
          }
        }
      }
    }
    return copied;
  }

  /// Whether [local], stored as [relPath], is a copy an earlier build cut
  /// short that the archive's [incoming] should replace; see
  /// [isCutShortCopy]. Asked after the archive's rows are merged, so the
  /// records it checks include the ones the archive brought.
  Future<bool> _isCutShort(File local, File incoming, String relPath) async {
    final int incomingSize;
    try {
      incomingSize = await incoming.length();
    } on FileSystemException {
      return false;
    }
    final cutShort = await isCutShortCopy(
      local,
      incomingSize,
      (size) => _repo.recordsFileOfSize(relPath, size),
    );
    if (cutShort) {
      _log.warning(
        'replacing a local file shorter than the archive\'s copy: $relPath',
      );
    }
    return cutShort;
  }

  // ---------------------------------------------------------------------------
  //  Misc helpers
  // ---------------------------------------------------------------------------

  /// Restores `ftp_credentials.json` only on a build that can also export
  /// it. The restore upserts profiles by uuid and keeps the stored password
  /// of a profile whose host it replaces, so on any other build an archive
  /// carrying the file could redirect a saved login to another server.
  Future<void> _restoreFtpCredentialsIfAllowed(
    AppDatabase db,
    String extractDir, {
    ProgressCallback? onProgress,
  }) async {
    if (!exportFtpPasswordsEnabled) {
      if (await File('$extractDir/ftp_credentials.json').exists()) {
        _log.warning(
          'archive carries ftp_credentials.json; ignored on this build',
        );
      }
      return;
    }
    await _restoreFtpPasswords(db, extractDir, onProgress: onProgress);
  }

  /// Reads `ftp_credentials.json` from [extractDir] (if present) and upserts
  /// each FTP profile together with its password into [FtpProfileRepository].
  ///
  /// Called after the DB has been (re-)opened so the repository can write to
  /// it. Any entry whose `password` field is empty is saved without touching
  /// the stored password (preserves an existing keystore entry).
  Future<void> _restoreFtpPasswords(
    AppDatabase db,
    String extractDir, {
    ProgressCallback? onProgress,
  }) async {
    final credFile = File('$extractDir/ftp_credentials.json');
    if (!await credFile.exists()) return;

    onProgress?.call('Restoring FTP credentials...');

    List<dynamic> list;
    try {
      list = jsonDecode(await credFile.readAsString()) as List<dynamic>;
    } catch (e, st) {
      _log.warning(
        'ftp_credentials.json is malformed — skipping restore',
        e,
        st,
      );
      return;
    }

    final profileRepo = FtpProfileRepository(db);
    for (final entry in list) {
      if (entry is! Map<String, dynamic>) continue;
      final password = entry['password'] as String?;
      final profileData = Map<String, Object?>.from(entry)..remove('password');
      try {
        final profile = FtpProfile.fromJson(profileData);
        // Pass password only when non-empty; null means "don't touch the
        // existing keystore entry" (FtpProfileRepository.save semantics).
        await profileRepo.save(
          profile,
          password: (password != null && password.isNotEmpty) ? password : null,
        );
      } catch (e, st) {
        _log.warning('Failed to restore FTP profile entry from archive', e, st);
      }
    }
  }

  /// Reads a single value from `configurations` by [key] using the open DB.
  Future<String?> _readConfigValue(String key) async {
    final rows = await appDatabase
        .customSelect(
          'SELECT value FROM configurations WHERE title = ? LIMIT 1',
          variables: [Variable<String>(key)],
        )
        .get();
    if (rows.isEmpty) return null;
    return rows.first.data['value'] as String?;
  }

  /// Writes (upserts) a value into `configurations` of [db].
  Future<void> _writeConfigValue(
    AppDatabase db,
    String key,
    String value,
  ) async {
    final now = _clock.nowMs();
    await db.customStatement(
      'INSERT INTO configurations (title, value, created_at, updated_at) '
      'VALUES (?, ?, ?, ?) '
      'ON CONFLICT(title) DO UPDATE SET value = excluded.value, '
      'updated_at = excluded.updated_at',
      [key, value, now, now],
    );
  }

  /// Parses the `copy_device_uuid_from_archive_on_import` flag from the raw
  /// JSON stored under [ConfigKey.archiveSyncImportExportConfig].
  ///
  /// Returns `true` **only** when the flag is explicitly `true`.
  /// Any other value — absent config row, absent key in the JSON object,
  /// `null` value, `false`, or unparseable JSON — returns `false`, so
  /// the local device_uuid is preserved.
  static bool copiesDeviceUuidFromArchive(String? raw) {
    if (raw == null || raw.isEmpty) return false;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      // null, absent key, false → all evaluate to false via == true.
      return map['copy_device_uuid_from_archive_on_import'] == true;
    } catch (e, st) {
      AppLogger.of('DataArchiveService').fine(
        'Malformed archive sync config JSON — treating copyDeviceUuid as false',
        e,
        st,
      );
      return false;
    }
  }
}
