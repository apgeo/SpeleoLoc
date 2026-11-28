import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' as drift;
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_trip_service.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/services/saved_file_info.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/clock.dart';
import 'package:speleoloc/utils/documentation_file_helper.dart';
import 'package:speleoloc/utils/file_digest.dart';
import 'package:speleoloc/utils/image_compression_settings.dart';
import 'package:speleoloc/utils/image_compressor.dart';
import 'package:speleoloc/utils/part_file_write.dart';

/// Stores documentation files in app storage and records them.
///
/// The editors and the bulk importer save through it; the file is copied or
/// written into [DocumentationFileHelper.storageSubDir] under a fresh name,
/// then [insertRecord] gives it a row, its parent link and its place in the
/// active trip.
class DocumentationFileService {
  DocumentationFileService({
    required IDocumentationRepository repository,
    required ChangeLogger changeLogger,
    required CaveTripService caveTripService,
    required Future<Directory> Function() baseDir,
    Clock clock = const SystemClock(),
  }) : _repository = repository,
       _changeLogger = changeLogger,
       _caveTripService = caveTripService,
       _baseDir = baseDir,
       _clock = clock;

  final IDocumentationRepository _repository;
  final ChangeLogger _changeLogger;
  final CaveTripService _caveTripService;
  final Future<Directory> Function() _baseDir;
  final Clock _clock;
  final _log = AppLogger.of('DocumentationFileService');

  static const String _subDir = DocumentationFileHelper.storageSubDir;

  /// Returns the documentation-files storage folder, creating it if it
  /// doesn't yet exist.
  Future<Directory> getStorageFolder() async {
    final dir = await _baseDir();
    final folder = Directory('${dir.path}/$_subDir');
    if (!await folder.exists()) await folder.create(recursive: true);
    return folder;
  }

  /// Builds a storage file name inside [folder] that does not yet exist.
  ///
  /// The millisecond timestamp is not unique on its own when many files are
  /// saved back-to-back (e.g. bulk import): two identically-named sources in
  /// the same millisecond would map to one path and clobber each other. A
  /// numeric suffix disambiguates that collision. Callers must save the file
  /// synchronously (relative to the event loop) after this returns so the
  /// reserved name isn't reused.
  String _uniqueStorageName(Directory folder, String baseName) {
    final ms = _clock.nowMs();
    var candidate = 'doc_${ms}_$baseName';
    var n = 1;
    while (File('${folder.path}/$candidate').existsSync()) {
      candidate = 'doc_${ms}_${n}_$baseName';
      n++;
    }
    return candidate;
  }

  /// Copies [sourceFile] into the documentation storage folder and returns a
  /// [SavedFileInfo] with everything needed for DB insertion.
  Future<SavedFileInfo> saveExternalFile(File sourceFile) async {
    final folder = await getStorageFolder();
    final baseName = sourceFile.path.split(Platform.pathSeparator).last;
    final outName = _uniqueStorageName(folder, baseName);
    final outPath = '${folder.path}/$outName';
    // Through a `.part`: a copy cut short (a full disk, the app killed) must
    // not leave a partial file under a name sync would take as whole.
    await copyThroughPart(sourceFile, File(outPath));

    final digest = await FileDigest.of(outPath);

    return SavedFileInfo(
      relativePath: '$_subDir/$outName',
      absolutePath: outPath,
      fileSize: digest.size,
      fileHash: digest.sha256Hex,
    );
  }

  /// Compresses the stored copy described by [info] and returns the info of
  /// what is on disk afterwards.
  ///
  /// Only ever pass a file already inside app storage (the result of
  /// [saveExternalFile]): the caver's original stays as picked. Compression
  /// writes JPEG, so a copy named `.png` or `.webp` is renamed to `.jpg`;
  /// otherwise its name would promise a format the bytes no longer have.
  /// A disabled setting or an undecodable file returns [info] unchanged.
  Future<SavedFileInfo> compressStoredPhoto(
    SavedFileInfo info,
    ImageCompressionSettings settings,
  ) async {
    final file = File(info.absolutePath);
    final compressed = await ImageCompressor.compressInBackground(
      await file.readAsBytes(),
      settings,
    );
    if (compressed == null) return info;
    await file.writeAsBytes(compressed, flush: true);

    var absolutePath = info.absolutePath;
    var relativePath = info.relativePath;
    final dot = absolutePath.lastIndexOf('.');
    final ext = dot >= 0 ? absolutePath.substring(dot + 1).toLowerCase() : '';
    if (ext != 'jpg' && ext != 'jpeg') {
      final stem = dot >= 0 ? absolutePath.substring(0, dot) : absolutePath;
      var target = '$stem.jpg';
      var n = 1;
      while (File(target).existsSync()) {
        target = '${stem}_$n.jpg';
        n++;
      }
      await file.rename(target);
      absolutePath = target;
      relativePath = '$_subDir/${target.split(Platform.pathSeparator).last}';
    }
    return SavedFileInfo(
      relativePath: relativePath,
      absolutePath: absolutePath,
      fileSize: compressed.length,
      fileHash: DocumentationFileHelper.computeSha256(compressed),
    );
  }

  /// Removes the stored copy described by [info] after a save that failed
  /// part way, unless a row already records it.
  Future<void> discardUnrecorded(SavedFileInfo info) async {
    final rows = await findDuplicates(
      fileSize: info.fileSize,
      fileHash: info.fileHash,
    );
    if (rows.any((r) => r.fileName == info.relativePath)) return;
    try {
      final file = File(info.absolutePath);
      if (await file.exists()) await file.delete();
    } on FileSystemException catch (e, st) {
      _log.warning(
        'Could not remove the stored copy ${info.absolutePath}',
        e,
        st,
      );
    }
  }

  /// Writes [bytes] to a new file inside the documentation storage folder and
  /// returns a [SavedFileInfo].
  ///
  /// [baseName] is the display file name (e.g. `my_notes.txt`).
  Future<SavedFileInfo> saveBytes({
    required String baseName,
    required Uint8List bytes,
  }) async {
    final folder = await getStorageFolder();
    final outName = _uniqueStorageName(folder, baseName);
    final outPath = '${folder.path}/$outName';
    await writeThroughPart(File(outPath), (out) => out.writeFrom(bytes));

    return SavedFileInfo(
      relativePath: '$_subDir/$outName',
      absolutePath: outPath,
      fileSize: bytes.length,
      fileHash: DocumentationFileHelper.computeSha256(bytes),
    );
  }

  /// Convenience wrapper around [saveBytes] for plain UTF-8 text content.
  Future<SavedFileInfo> saveText({
    required String baseName,
    required String content,
  }) {
    return saveBytes(
      baseName: baseName,
      bytes: Uint8List.fromList(utf8.encode(content)),
    );
  }

  /// Creates the DB record and optional geofeature link in a single
  /// transaction. Returns the newly inserted row id.
  ///
  /// [title] and [description] are the user-facing metadata.
  /// [savedFile] comes from one of the `save*` methods above.
  /// [parentLink] connects the file to a cave / cave-place / cave-area.
  ///
  /// When the row cannot be inserted the stored file is removed, since
  /// nothing would ever name it again; [savedFile] must therefore be a fresh
  /// copy from a `save*` method, not a file another row already names.
  Future<Uuid> insertRecord({
    required String title,
    String? description,
    required SavedFileInfo savedFile,
    String? fileType,
    DocumentationGeofeatureLink? parentLink,
    String? textContent,
  }) async {
    final effectiveType =
        fileType ??
        DocumentationFileHelper.detectFileType(savedFile.relativePath);

    _log.fine(
      'Inserting record: title="$title", file="${savedFile.relativePath}", size=${savedFile.fileSize}, hash=${savedFile.fileHash}, type=$effectiveType, parentLink=${parentLink != null ? 'geofeatureUuid=${parentLink.geofeatureUuid}' : 'none'}',
    );
    final companion =
        DocumentationFilesCompanion.insert(
          uuid: Uuid.v7(),
          title: title,
          fileName: savedFile.relativePath,
          fileSize: savedFile.fileSize,
          fileType: effectiveType,
        ).copyWith(
          description: drift.Value(description),
          fileHash: drift.Value(savedFile.fileHash),
          createdAt: drift.Value(_clock.nowMs()),
        );

    final Uuid docId;
    try {
      docId = await _repository.insertDocumentationFile(
        companion: companion,
        parentLink: parentLink,
      );
    } catch (_) {
      await _deleteUnrecorded(savedFile.absolutePath);
      rethrow;
    }
    await _changeLogger.logInsert('documentation_files', docId);
    await _caveTripService.linkDocument(
      docId,
      documentTitle: title,
      textContent: textContent,
    );
    return docId;
  }

  // The save has already failed; a file left behind only takes space, so a
  // failed delete is logged rather than hiding the original error.
  Future<void> _deleteUnrecorded(String absolutePath) async {
    try {
      final f = File(absolutePath);
      if (await f.exists()) await f.delete();
    } catch (e, st) {
      _log.warning('Could not remove the unrecorded file $absolutePath', e, st);
    }
  }

  /// Returns matching documentation files that share the same size+hash.
  Future<List<DocumentationFile>> findDuplicates({
    required int fileSize,
    required String fileHash,
  }) {
    return _repository.findDuplicates(fileSize: fileSize, fileHash: fileHash);
  }
}
