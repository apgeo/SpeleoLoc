import 'dart:io';

/// Appended to a file's path while its content is being written.
const String partFileSuffix = '.part';

/// The sibling that a write to [dest] fills before it takes [dest]'s name.
File partFileOf(File dest) => File('${dest.path}$partFileSuffix');

// Imports and syncs skip a file that already exists by name, so a file cut
// short at its final name — the app killed mid-write — would pass for the
// whole one for good. Writing to a sibling and renaming it once whole and
// flushed means [dest] only ever holds a complete file: what it held before,
// or the new content. A write that fails removes its `.part`; one left by a
// killed run is overwritten by the next attempt.

/// Writes [dest] through `<dest>.part`, which [write] fills, renamed onto
/// [dest] only once [write] returns and the content is flushed to disk.
void writeThroughPartSync(
  File dest,
  void Function(RandomAccessFile out) write,
) {
  final part = partFileOf(dest);
  var complete = false;
  try {
    final out = part.openSync(mode: FileMode.write);
    try {
      write(out);
      out.flushSync();
    } finally {
      out.closeSync();
    }
    part.renameSync(dest.path);
    complete = true;
  } finally {
    if (!complete) {
      try {
        if (part.existsSync()) part.deleteSync();
      } on FileSystemException {
        // Overwritten by the next attempt.
      }
    }
  }
}

/// [writeThroughPartSync] without blocking the isolate.
Future<void> writeThroughPart(
  File dest,
  Future<void> Function(RandomAccessFile out) write,
) async {
  final part = partFileOf(dest);
  var complete = false;
  try {
    final out = await part.open(mode: FileMode.write);
    try {
      await write(out);
      await out.flush();
    } finally {
      await out.close();
    }
    await part.rename(dest.path);
    complete = true;
  } finally {
    if (!complete) {
      try {
        if (await part.exists()) await part.delete();
      } on FileSystemException {
        // Overwritten by the next attempt.
      }
    }
  }
}

/// Copies [source] onto [dest] through [writeThroughPart], in chunks, so
/// memory stays flat however large the file is.
Future<void> copyThroughPart(File source, File dest) =>
    writeThroughPart(dest, (out) async {
      await for (final chunk in source.openRead()) {
        await out.writeFrom(chunk);
      }
    });
