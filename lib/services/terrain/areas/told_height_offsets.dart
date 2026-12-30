import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// How much higher some ground counts than from sea level, by its source id,
/// as its installation said last. An administrator can put that number right
/// without touching the tiles, so it may differ from the one an area was
/// downloaded with; this one holds.
///
/// Kept beside the areas and not in them: writing into a file that a view
/// reads, or that is cut short, could cost the caver the whole area.
class ToldHeightOffsets {
  ToldHeightOffsets(String folder)
    : _file = File(p.join(folder, 'height_offsets.json'));

  final File _file;

  /// Blocks on the disk. Empty when nothing usable is there: the areas then
  /// count as they did when they came.
  Map<String, double> readSync() {
    try {
      final json = jsonDecode(_file.readAsStringSync());
      if (json is! Map) return const {};
      return {
        for (final MapEntry(:key, :value) in json.entries)
          if (value is num && value.isFinite) '$key': value.toDouble(),
      };
    } on FileSystemException {
      return const {};
    } on FormatException {
      return const {};
    }
  }

  /// Blocks on the disk.
  void writeSync(Map<String, double> offsets) {
    final part = File('${_file.path}.part')
      ..writeAsStringSync(jsonEncode(offsets), flush: true);
    part.renameSync(_file.path);
  }
}
