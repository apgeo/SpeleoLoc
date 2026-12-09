import 'dart:io';

import 'package:drift/drift.dart' as drift;
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/documentation_file_service.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/services/storage/document_import_source.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/documentation_file_helper.dart';
import 'package:speleoloc/utils/image_compression_settings.dart';

/// What became of one file in a bulk import.
///
/// [documentUuid] is set for a stored file *and* for one skipped as a
/// duplicate — in that case it is the document already attached to the
/// geofeature that the file matched. Callers that need to reference the
/// stored document afterwards (the trip-media import binds it to a track
/// point) need the duplicate's uuid just as much as a fresh one.
class CaveDocImportFileResult {
  CaveDocImportFileResult({
    required this.sourcePath,
    this.documentUuid,
    this.wasDuplicate = false,
    this.failed = false,
  });

  final String sourcePath;
  final Uuid? documentUuid;
  final bool wasDuplicate;
  final bool failed;
}

/// Per-directory outcome of a bulk cave-document import.
class CaveDirImportOutcome {
  int imported = 0;
  int skippedDuplicates = 0;
  int failed = 0;

  /// One entry per file passed in, in call order.
  final List<CaveDocImportFileResult> files = [];

  int get processed => imported + skippedDuplicates + failed;
}

/// Bulk-attaches files to a geofeature (cave / cave place / cave area), reusing
/// the same storage, hashing and compression rules as the interactive
/// single-file importer.
///
/// UI-free by design; callers ([CaveDocumentImportPage] for the per-cave
/// directory import, and the documents page for multi-file selection) resolve
/// the target link and this service performs the copy + insert.
class CaveDocumentImportService {
  CaveDocumentImportService(this._docRepo, this._changeLogger, this._files);

  final IDocumentationRepository _docRepo;
  final ChangeLogger _changeLogger;
  final DocumentationFileService _files;
  final _log = AppLogger.of('CaveDocumentImportService');

  /// Imports [files] into the geofeature identified by [link], attaching each
  /// via that link. Files whose stored size+hash already match a document
  /// linked to the same geofeature are skipped, so re-running is idempotent.
  ///
  /// [onFileDone] fires once per processed file (for progress reporting).
  Future<CaveDirImportOutcome> importFilesToGeofeature({
    required DocumentationGeofeatureLink link,
    required List<File> files,
    required bool compressImages,
    void Function()? onFileDone,
  }) => _import(
    link: link,
    sources: [for (final f in files) _LocalSource(f)],
    tempDir: null,
    compressImages: compressImages,
    onFileDone: onFileDone,
  );

  /// Like [importFilesToGeofeature], for sources that may first have to be
  /// copied to a local file (SAF documents): each one is materialized into
  /// [tempDir] only when its turn comes, and that temporary copy is removed
  /// as soon as the file is stored. Copying a whole folder up front would
  /// need twice its size free and run out of space part-way on a full phone.
  ///
  /// A source that cannot be read counts as failed, with its name as the
  /// result's `sourcePath`.
  Future<CaveDirImportOutcome> importSourcesToGeofeature({
    required DocumentationGeofeatureLink link,
    required List<ImportableFile> sources,
    required Directory tempDir,
    required bool compressImages,
    void Function()? onFileDone,
  }) => _import(
    link: link,
    sources: sources,
    tempDir: tempDir,
    compressImages: compressImages,
    onFileDone: onFileDone,
  );

  Future<CaveDirImportOutcome> _import({
    required DocumentationGeofeatureLink link,
    required List<ImportableFile> sources,
    required Directory? tempDir,
    required bool compressImages,
    void Function()? onFileDone,
  }) async {
    final outcome = CaveDirImportOutcome();

    // Snapshot the (size, hash) of documents already attached to this
    // geofeature so repeated imports don't create duplicate rows.
    final existingKeys = <String, Uuid>{};
    try {
      final existing = await _docRepo.getDocumentationFiles(parentLink: link);
      for (final d in existing) {
        if (d.fileHash != null) {
          existingKeys['${d.fileSize}:${d.fileHash}'] = d.uuid;
        }
      }
    } catch (e, st) {
      _log.warning(
        'Could not load existing docs for ${link.type.dbValue} '
        '${link.geofeatureUuid}',
        e,
        st,
      );
    }

    final compressionSettings = compressImages
        ? await ImageCompressionSettings.load()
        : null;

    for (final source in sources) {
      // The copy in app storage until a row records it: a failure before
      // then removes it, or nothing would ever point at it again.
      String? unrecorded;
      File? file;
      try {
        file = await source.materialize(tempDir ?? Directory.systemTemp);
        // Always copy into app storage first; the user's original files are
        // never modified (compression happens on the stored copy only).
        var info = await _files.saveExternalFile(file);
        unrecorded = info.absolutePath;
        final fileType = DocumentationFileHelper.detectFileType(
          info.relativePath,
        );

        if (fileType == 'photo' &&
            compressionSettings != null &&
            compressionSettings.enabled) {
          info = await _files.compressStoredPhoto(info, compressionSettings);
          unrecorded = info.absolutePath;
        }

        final key = '${info.fileSize}:${info.fileHash}';
        final duplicateOf = existingKeys[key];
        if (duplicateOf != null) {
          unrecorded = null;
          await _deleteQuietly(info.absolutePath);
          outcome.skippedDuplicates++;
          outcome.files.add(
            CaveDocImportFileResult(
              sourcePath: file.path,
              documentUuid: duplicateOf,
              wasDuplicate: true,
            ),
          );
          continue;
        }

        final companion =
            DocumentationFilesCompanion.insert(
              uuid: Uuid.v7(),
              title: _titleFromFileName(_baseName(file.path)),
              fileName: info.relativePath,
              fileSize: info.fileSize,
              fileType: fileType,
            ).copyWith(
              fileHash: drift.Value(info.fileHash),
              createdAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
            );

        final docUuid = await _docRepo.insertDocumentationFile(
          companion: companion,
          parentLink: link,
        );
        unrecorded = null;
        await _changeLogger.logInsert('documentation_files', docUuid);
        existingKeys[key] = docUuid;
        outcome.imported++;
        outcome.files.add(
          CaveDocImportFileResult(sourcePath: file.path, documentUuid: docUuid),
        );
      } catch (e, st) {
        final sourcePath = file?.path ?? source.name;
        _log.warning('Failed to import $sourcePath', e, st);
        if (unrecorded != null) await _deleteQuietly(unrecorded);
        outcome.failed++;
        outcome.files.add(
          CaveDocImportFileResult(sourcePath: sourcePath, failed: true),
        );
      } finally {
        // Only a copy made into tempDir is ours to remove; a source that is
        // already a local file is the user's original.
        if (file != null &&
            tempDir != null &&
            p.isWithin(tempDir.path, file.path)) {
          await _deleteQuietly(file.path);
        }
        onFileDone?.call();
      }
    }
    return outcome;
  }

  Future<void> _deleteQuietly(String absolutePath) async {
    try {
      final f = File(absolutePath);
      if (await f.exists()) await f.delete();
    } catch (e, st) {
      _log.warning('Could not remove the stored copy $absolutePath', e, st);
    }
  }

  static String _baseName(String path) =>
      path.split(Platform.pathSeparator).last;

  static String _titleFromFileName(String baseName) {
    final dot = baseName.lastIndexOf('.');
    final stem = dot > 0 ? baseName.substring(0, dot) : baseName;
    return stem.isEmpty ? baseName : stem;
  }
}

/// A file that is already local: it is imported in place, never copied to a
/// temporary folder and never removed.
class _LocalSource implements ImportableFile {
  _LocalSource(this._file);

  final File _file;

  @override
  String get name => _file.path;

  @override
  Future<File> materialize(Directory tempDir) async => _file;
}
