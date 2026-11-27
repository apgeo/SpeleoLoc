import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_model/survey_model_format.dart';
import 'package:speleoloc/services/documentation_file_service.dart';
import 'package:speleoloc/services/saved_file_info.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/image_compression_settings.dart';

/// Shared helper for documentation file storage, hashing, and DB insertion.
///
/// Used by [TextDocumentEditorPage] and any future editor screens that need
/// to persist documentation files.
class DocumentationFileHelper {
  DocumentationFileHelper._();

  /// Sub-directory inside the app documents folder where documentation files
  /// are stored.
  static const String storageSubDir = 'documentation_files';

  // -----------------------------------------------------------------------
  //  File type detection
  // -----------------------------------------------------------------------

  /// Extensions stored as `video`, without the dot.
  ///
  /// The one list: the type detection, the video viewer's registration and
  /// the media import's picker all read it. They used to keep their own,
  /// and a phone's `.3gp` or an exported `.m4v` was recognised as a video
  /// by the picker and then stored as `unknown`.
  static const Set<String> videoExtensions = {
    'mp4',
    'mov',
    'm4v',
    '3gp',
    'avi',
    'mkv',
    'webm',
  };

  /// Returns a canonical file-type string (used in `documentation_files.file_type`)
  /// based on the file extension.
  static String detectFileType(String fileName) {
    final dot = fileName.lastIndexOf('.');
    final ext = dot >= 0 ? fileName.substring(dot + 1).toLowerCase() : '';
    if (['png', 'jpg', 'jpeg', 'gif', 'bmp', 'webp', 'heic'].contains(ext)) {
      return 'photo';
    }
    if (videoExtensions.contains(ext)) return 'video';
    if (['mp3', 'wav', 'ogg', 'm4a', 'flac'].contains(ext)) return 'audio';
    if (['txt', 'rtf', 'doc', 'docx', 'odt', 'pdf', 'md'].contains(ext)) {
      return 'text_document';
    }
    if (SurveyModelFormat.fromFileName(fileName) != null) return 'survey_model';
    return 'unknown';
  }

  // -----------------------------------------------------------------------
  //  SHA-256
  // -----------------------------------------------------------------------

  /// Compute SHA-256 hex string from raw bytes.
  static String computeSha256(Uint8List bytes) {
    return sha256.convert(bytes).toString();
  }

  // Until every caller takes [DocumentationFileService] from its provider,
  // these forward to one built from the root container.
  static DocumentationFileService get _service => DocumentationFileService(
    repository: documentationRepository,
    changeLogger: changeLogger,
    caveTripService: caveTripService,
    baseDir: getApplicationDocumentsDirectory,
  );

  static Future<Directory> getStorageFolder() => _service.getStorageFolder();

  static Future<SavedFileInfo> saveExternalFile(File sourceFile) =>
      _service.saveExternalFile(sourceFile);

  static Future<SavedFileInfo> compressStoredPhoto(
    SavedFileInfo info,
    ImageCompressionSettings settings,
  ) => _service.compressStoredPhoto(info, settings);

  static Future<SavedFileInfo> saveBytes({
    required String baseName,
    required Uint8List bytes,
  }) => _service.saveBytes(baseName: baseName, bytes: bytes);

  static Future<SavedFileInfo> saveText({
    required String baseName,
    required String content,
  }) => _service.saveText(baseName: baseName, content: content);

  static Future<Uuid> insertRecord({
    required String title,
    String? description,
    required SavedFileInfo savedFile,
    String? fileType,
    DocumentationGeofeatureLink? parentLink,
    String? textContent,
  }) => _service.insertRecord(
    title: title,
    description: description,
    savedFile: savedFile,
    fileType: fileType,
    parentLink: parentLink,
    textContent: textContent,
  );

  static Future<List<DocumentationFile>> findDuplicates({
    required int fileSize,
    required String fileHash,
  }) => _service.findDuplicates(fileSize: fileSize, fileHash: fileHash);
}
