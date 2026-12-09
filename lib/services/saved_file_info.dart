/// Where a file saved into documentation storage landed, and what it holds:
/// everything a `documentation_files` row needs about it.
class SavedFileInfo {
  const SavedFileInfo({
    required this.relativePath,
    required this.absolutePath,
    required this.fileSize,
    required this.fileHash,
  });

  /// Path relative to the app documents directory (stored in DB).
  final String relativePath;

  /// Absolute path on disk.
  final String absolutePath;

  /// File size in bytes.
  final int fileSize;

  /// SHA-256 hex hash of the file content.
  final String fileHash;
}
