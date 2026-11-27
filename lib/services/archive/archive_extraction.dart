import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive_io.dart' hide ZLibDecoder;
import 'package:speleoloc/utils/contained_path.dart';

/// The entries [extractArchiveInto] left out: those named to land outside
/// the folder, and why each one that could not be written failed, by entry
/// name.
typedef ArchiveExtraction = ({
  List<String> outside,
  Map<String, String> failures,
});

/// Writes every regular file entry of [archive] under [destDir], keeping its
/// relative path, and reports the entries it left out.
///
/// The `archive` package does not check entry names, and an imported archive
/// can come from anyone, so each name is confined here. Folder and
/// symbolic-link entries are never materialised. An entry that cannot be
/// written — say the archive also holds a file named like one of its
/// folders — is left out and reported, and the others are still written.
///
/// Each entry is copied or inflated to disk in chunks: the package's own
/// `content` holds a whole entry in memory, and an archive can carry a
/// multi-gigabyte video. Synchronous, so run it off the UI isolate; see
/// [extractZipFileInto].
ArchiveExtraction extractArchiveInto(Archive archive, Directory destDir) {
  final outside = <String>[];
  final failures = <String, String>{};
  for (final entry in archive) {
    if (!entry.isFile || entry.isSymbolicLink) continue;
    final destPath = containedPath(destDir.path, entry.name);
    if (destPath == null) {
      outside.add(entry.name);
      continue;
    }
    final raw = entry.rawContent;
    if (raw == null) continue;
    final outFile = File(destPath);
    try {
      outFile.parent.createSync(recursive: true);
      _writeEntry(entry, raw, outFile);
    } on FileSystemException catch (e) {
      failures[entry.name] = '$e';
    }
  }
  return (outside: outside, failures: failures);
}

/// [extractArchiveInto] for the zip file at [zipPath], on a background
/// isolate so neither reading nor inflating blocks the UI.
Future<ArchiveExtraction> extractZipFileInto(String zipPath, String destDir) =>
    Isolate.run(
      () => _withZip(
        zipPath,
        (archive) => extractArchiveInto(archive, Directory(destDir)),
      ),
    );

/// What [extractZipEntriesTo] did with the entries it was given.
class ZipEntriesExtraction {
  const ZipEntriesExtraction({
    required this.written,
    required this.failures,
    required this.missing,
  });

  /// How many entries were written.
  final int written;

  /// Why each entry that could not be written failed, by entry name.
  final Map<String, String> failures;

  /// Entries the zip does not hold.
  final List<String> missing;
}

/// Writes each entry of the zip at [zipPath] that [destinations] names to
/// the path it maps to, on a background isolate, copied or inflated in
/// chunks as [extractArchiveInto] does, so memory stays flat however large
/// an entry is. An existing file at a destination is replaced, but only
/// once its entry has been written whole.
///
/// The destinations are written as given: the caller confines them, and
/// creates their folders. One entry that cannot be written does not stop
/// the others.
Future<ZipEntriesExtraction> extractZipEntriesTo(
  String zipPath,
  Map<String, String> destinations,
) => Isolate.run(
  () => _withZip(zipPath, (archive) {
    var written = 0;
    final failures = <String, String>{};
    final missing = <String>[];
    for (final MapEntry(key: name, value: destPath) in destinations.entries) {
      final entry = archive.findFile(name);
      final raw = entry?.rawContent;
      if (entry == null || raw == null) {
        missing.add(name);
        continue;
      }
      try {
        _writeEntry(entry, raw, File(destPath));
        written++;
      } catch (e) {
        failures[name] = '$e';
      }
    }
    return ZipEntriesExtraction(
      written: written,
      failures: failures,
      missing: missing,
    );
  }),
);

/// The names of every file entry of the zip at [zipPath], and the content
/// of those named in [wanted] that it holds, read on a background isolate.
///
/// Only for small entries such as a manifest or table dumps: each wanted
/// entry is held whole. The rest of the zip is never read.
Future<({List<String> fileNames, Map<String, Uint8List> contents})>
readZipEntries(String zipPath, Set<String> wanted) => Isolate.run(
  () => _withZip(zipPath, (archive) {
    final fileNames = <String>[];
    final contents = <String, Uint8List>{};
    for (final entry in archive) {
      if (!entry.isFile) continue;
      fileNames.add(entry.name);
      if (wanted.contains(entry.name)) {
        final content = entry.content as List<int>;
        contents[entry.name] = content is Uint8List
            ? content
            : Uint8List.fromList(content);
      }
    }
    return (fileNames: fileNames, contents: contents);
  }),
);

void _deleteQuietly(File file) {
  try {
    if (file.existsSync()) file.deleteSync();
  } on FileSystemException {
    // Left for the next import to report again.
  }
}

/// Runs [read] on the zip at [zipPath], opened through a file stream so
/// entries are read from disk as they are needed.
T _withZip<T>(String zipPath, T Function(Archive archive) read) {
  final input = InputFileStream(zipPath);
  try {
    return read(ZipDecoder().decodeBuffer(input));
  } finally {
    input.closeSync();
  }
}

const int _chunkBytes = 1 << 20;

/// Appended to a destination's path while its entry is being written.
const String _partSuffix = '.part';

/// Writes [entry] to [dest] through a sibling `<dest>.part` that is renamed
/// onto [dest] only once the entry is whole. Asset imports skip a
/// destination that already exists, so a file cut short at its final name —
/// the app killed mid-entry — would pass for the whole entry for good. A
/// write that fails removes its `.part` and leaves whatever [dest] held
/// before untouched; a `.part` left by a killed run is overwritten by the
/// next attempt.
void _writeEntry(ArchiveFile entry, InputStreamBase raw, File dest) {
  final method = entry.compressionType;
  final whole = method != ArchiveFile.STORE && method != ArchiveFile.DEFLATE
      // Methods this app never writes (bzip2 from another tool) go through
      // the package, whole.
      ? entry.content as List<int>
      : null;
  final part = File('${dest.path}$_partSuffix');
  var complete = false;
  try {
    final out = part.openSync(mode: FileMode.write);
    try {
      if (whole != null) {
        out.writeFromSync(whole);
      } else {
        final sink = _FileSink(out);
        final Sink<List<int>> target = method == ArchiveFile.DEFLATE
            ? ZLibDecoder(raw: true).startChunkedConversion(sink)
            : sink;
        raw.reset();
        while (!raw.isEOS) {
          target.add(raw.readBytes(_chunkBytes).toUint8List());
        }
        target.close();
      }
      out.flushSync();
    } finally {
      out.closeSync();
    }
    part.renameSync(dest.path);
    complete = true;
  } finally {
    if (!complete) _deleteQuietly(part);
  }
}

class _FileSink implements Sink<List<int>> {
  _FileSink(this._file);

  final RandomAccessFile _file;

  @override
  void add(List<int> data) => _file.writeFromSync(data);

  @override
  void close() {}
}
