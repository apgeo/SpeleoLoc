/// Shared data classes for [DataArchiveService] (export / import).
///
/// Kept apart from the service orchestration logic so the plain data
/// structures can be used without it. Re-exported by
/// `data_archive_service.dart` so existing imports continue to compile
/// unchanged.
library;

/// Parametrises what is included in an export archive.
class ExportSettings {
  final bool includeDocumentationFiles;
  final bool includeRasterMaps;
  final bool diffOnly;
  final List<int>? caveIds; // null = all caves (future use)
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
  /// for a "changes only" one, which leaves the baseline where it is.
  final int? baselineMs;

  const ExportedArchive({required this.path, this.baselineMs});
}

/// Replace vs Merge when importing into an existing database.
enum ImportMode { replace, merge }

/// Optional progress reporting.
typedef ProgressCallback = void Function(String message);
