import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive_io.dart' hide ZLibDecoder;
import 'package:speleoloc/utils/contained_path.dart';
import 'package:speleoloc/utils/part_file_write.dart';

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
    final outFile = File(destPath);
    try {
      outFile.parent.createSync(recursive: true);
      _writeEntry(entry, outFile);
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
      if (entry == null || entry.rawContent == null) {
        missing.add(name);
        continue;
      }
      try {
        _writeEntry(entry, File(destPath));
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

/// The names of every file entry of the zip at [zipPath], the size each
/// one unpacks to, and the content of those named in [wanted] that it
/// holds, read on a background isolate.
///
/// Only for small entries such as a manifest or table dumps: each wanted
/// entry is held whole. The rest of the zip is never read; the sizes come
/// from its directory.
Future<
  ({
    List<String> fileNames,
    Map<String, int> sizes,
    Map<String, Uint8List> contents,
  })
>
readZipEntries(String zipPath, Set<String> wanted) => Isolate.run(
  () => _withZip(zipPath, (archive) {
    final fileNames = <String>[];
    final sizes = <String, int>{};
    final contents = <String, Uint8List>{};
    for (final entry in archive) {
      if (!entry.isFile) continue;
      fileNames.add(entry.name);
      sizes[entry.name] = entry.size;
      if (wanted.contains(entry.name)) {
        if (entry.rawContent case final ZipFile file) {
          _checkMethod(entry.name, file);
        }
        contents[entry.name] = entry.content;
      }
    }
    return (fileNames: fileNames, sizes: sizes, contents: contents);
  }),
);

/// Runs [read] on the zip at [zipPath], opened through a file stream so
/// entries are read from disk as they are needed.
T _withZip<T>(String zipPath, T Function(Archive archive) read) {
  final input = InputFileStream(zipPath);
  try {
    return read(ZipDecoder().decodeStream(input));
  } finally {
    input.closeSync();
  }
}

const int _chunkBytes = 1 << 20;

/// Writes [entry] to [dest] through [writeThroughPartSync], so [dest] holds
/// either what it held before or the whole entry.
void _writeEntry(ArchiveFile entry, File dest) {
  final content = entry.rawContent!;
  if (content is ZipFile) _checkMethod(entry.name, content);
  // Bzip2, which this app never writes, goes through the package, whole.
  final whole = entry.compression == CompressionType.bzip2
      ? entry.content
      : null;
  writeThroughPartSync(dest, (out) {
    if (whole != null) {
      out.writeFromSync(whole);
      return;
    }
    final raw = content.getStream(decompress: false);
    final sink = _FileSink(out);
    final Sink<List<int>> target = entry.compression == CompressionType.deflate
        ? ZLibDecoder(raw: true).startChunkedConversion(sink)
        : sink;
    raw.reset();
    while (!raw.isEOS) {
      target.add(raw.readBytes(_chunkBytes).toUint8List());
    }
    target.close();
  });
}

/// Throws when [file] is packed by a method the `archive` package does not
/// know. The package takes such an entry for a stored one, which would write
/// its packed bytes as if they were the file.
void _checkMethod(String name, ZipFile file) {
  const known = {
    ZipFile.zipCompressionStore,
    ZipFile.zipCompressionDeflate,
    ZipFile.zipCompressionBZip2,
  };
  final method = file.header?.compressionMethod;
  if (method != null && !known.contains(method)) {
    throw FileSystemException('unsupported zip compression $method', name);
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
