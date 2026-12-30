import 'dart:io';

import 'package:path/path.dart' as p;

/// The files of one cached cave, named by its survey file's SHA-256.
class CaveGeometryFiles {
  CaveGeometryFiles(String folder, this.sha256Hex)
    : line = File(p.join(folder, '$sha256Hex.line')),
      walls = File(p.join(folder, '$sha256Hex.glb'));

  final String sha256Hex;

  /// The survey line, and how many wall triangles there are.
  final File line;

  /// The walls. Missing when there are none, or too many.
  final File walls;

  static final RegExp _name = RegExp(r'^([0-9a-f]{64})\.');

  /// The hash the file at [path] belongs to, or null when it is none of
  /// these. A file still being written counts to its entry.
  static String? hashIn(String path) =>
      _name.firstMatch(p.basename(path))?.group(1);
}
