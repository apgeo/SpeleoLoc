import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// The height tiles fetched for an area that is not finished, one file each,
/// so that a download cut short goes on where it stopped.
class SourceTileCache {
  SourceTileCache(this.folder);

  final Directory folder;

  final Set<Future<void>> _writing = {};

  File _file(SourceTileId id) =>
      File(p.join(folder.path, '${id.z}_${id.x}_${id.y}'));

  /// Whether [id] was fetched, and its bytes: null when the source has no
  /// such tile.
  Future<({bool held, Uint8List? bytes})> read(SourceTileId id) async {
    final file = _file(id);
    if (!await file.exists()) return (held: false, bytes: null);
    final bytes = await file.readAsBytes();
    return (held: true, bytes: bytes.isEmpty ? null : bytes);
  }

  /// An empty file remembers that the source has no such tile. The rename
  /// keeps a write cut short from passing for a tile.
  Future<void> write(SourceTileId id, Uint8List? bytes) {
    late final Future<void> writing;
    writing = _write(id, bytes).whenComplete(() => _writing.remove(writing));
    _writing.add(writing);
    return writing;
  }

  Future<void> _write(SourceTileId id, Uint8List? bytes) async {
    final file = _file(id);
    final part = File('${file.path}.part');
    await part.writeAsBytes(bytes ?? const []);
    await part.rename(file.path);
  }

  Future<void> deleteIfEmpty() async {
    if (await folder.exists() && await folder.list().isEmpty) {
      await folder.delete();
    }
  }

  /// Lets the writes under way end first: a file that comes while the folder
  /// is being emptied would keep it from being deleted.
  Future<void> delete() async {
    await Future.wait([
      for (final writing in _writing) writing.catchError((Object _) {}),
    ]);
    if (await folder.exists()) await folder.delete(recursive: true);
  }
}
