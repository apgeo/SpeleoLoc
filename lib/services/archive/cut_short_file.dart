import 'dart:io';

/// Whether [local], a stored file that an archive also carries at
/// [incomingSize] bytes, is a copy an earlier build cut short — the app
/// killed mid-copy — that the archive's copy should replace.
///
/// New content is stored under a fresh name, so a stored file shorter than
/// the archive's copy of it is taken for a cut-short one, unless
/// [recordsSize] finds a record naming its size: then it is a file of its
/// own that merely shares the name, and is kept. A longer local file is
/// always kept, as the archive's copy may be the cut-short one, exported
/// from a phone that held it so. So is one whose size cannot be read.
Future<bool> isCutShortCopy(
  File local,
  int incomingSize,
  Future<bool> Function(int localSize) recordsSize,
) async {
  final int localSize;
  try {
    localSize = await local.length();
  } on FileSystemException {
    return false;
  }
  if (localSize >= incomingSize) return false;
  return !await recordsSize(localSize);
}
