import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:speleoloc/services/cave_model/survey_model_format.dart';

/// Pure rules shared by everything that stores or reads documentation
/// files: where they live, what type a name stands for, and how content is
/// hashed. Storing and recording them is `DocumentationFileService`'s job.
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
}
