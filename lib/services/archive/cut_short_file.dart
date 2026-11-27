import 'dart:io';

/// Whether [local], a stored file that an archive also carries at
/// [incomingSize] bytes, is a copy an earlier build cut short — the app
/// killed mid-copy — that the archive's copy should replace.
///
/// A stored file is otherwise kept whatever the archive holds under its
/// name, so the archive's copy has to be vouched for: [recordsSize] must
/// find a record naming the file at [incomingSize] bytes, as checked
/// against the records after the archive's rows were merged, and the
/// stored file must be shorter than that. A file no record describes, or
/// one whose record leaves the size out, is kept: a shorter one may simply
/// be the newer. So is one a record also names at its own size, a file of
/// its own that merely shares the name; a longer one, as the archive's copy
/// may be the cut-short one, exported from a phone that held it so; and
/// one whose size cannot be read.
Future<bool> isCutShortCopy(
  File local,
  int incomingSize,
  Future<bool> Function(int size) recordsSize,
) async {
  final int localSize;
  try {
    localSize = await local.length();
  } on FileSystemException {
    return false;
  }
  if (localSize >= incomingSize) return false;
  return await recordsSize(incomingSize) && !await recordsSize(localSize);
}
