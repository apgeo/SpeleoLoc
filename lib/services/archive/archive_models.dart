/// Shared data classes for [DataArchiveService] (export / import).
///
/// Kept apart from the service orchestration logic so the plain data
/// structures can be used without it. Re-exported by
/// `data_archive_service.dart` so existing imports continue to compile
/// unchanged.
library;

import 'package:speleoloc/utils/uuid.dart';

/// Parametrises what is included in an export archive.
class ExportSettings {
  final bool includeDocumentationFiles;
  final bool includeRasterMaps;
  final bool diffOnly;

  /// The caves to export, with what belongs to them and nothing else; null
  /// for the whole database. Such an archive is made to be handed on, so it
  /// always carries its files whole and never FTP passwords, whatever
  /// [diffOnly] and [includeFtpPasswords] say.
  final Set<Uuid>? caveIds;
  final bool includeFtpPasswords;

  const ExportSettings({
    this.includeDocumentationFiles = true,
    this.includeRasterMaps = true,
    this.diffOnly = false,
    this.caveIds,
    this.includeFtpPasswords = false,
  });
}

/// An export archive written by [DataArchiveService.exportArchive].
class ExportedArchive {
  /// Where the zip was written.
  final String path;

  /// When the export began, in epoch milliseconds, for a full export; null
  /// for a "changes only" one and one of selected caves, which leave the
  /// baseline where it is.
  final int? baselineMs;

  /// In an export of selected caves, how many of their trips and documents
  /// were left out because they concern another cave as well.
  final int leftOutTrips;
  final int leftOutDocuments;

  const ExportedArchive({
    required this.path,
    this.baselineMs,
    this.leftOutTrips = 0,
    this.leftOutDocuments = 0,
  });
}

/// Thrown by a replace import of an archive that holds selected caves only:
/// replacing would delete every other cave here. Nothing was changed.
class SelectedCavesArchiveException implements Exception {
  const SelectedCavesArchiveException();

  @override
  String toString() =>
      'SelectedCavesArchiveException: the archive holds selected caves only '
      'and can only be merged';
}

/// Replace vs Merge when importing into an existing database.
enum ImportMode { replace, merge }

/// Optional progress reporting.
typedef ProgressCallback = void Function(String message);
