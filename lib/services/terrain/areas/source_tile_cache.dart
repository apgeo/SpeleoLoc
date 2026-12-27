import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// The tiles fetched for an area that is not finished, one file each, so that
/// a download cut short goes on where it stopped. A folder holds height tiles
/// or ready-made ground, never both: it belongs to one area of one source.
class SourceTileCache {
  SourceTileCache(this.folder);

  final Directory folder;

  final Set<Future<void>> _writing = {};

  File _file(int z, int x, int y) => File(p.join(folder.path, '${z}_${x}_$y'));

  /// Whether [id] was fetched, and its bytes: null when the source has no
  /// such tile.
  Future<({bool held, Uint8List? bytes})> read(SourceTileId id) async {
    final file = _file(id.z, id.x, id.y);
    if (!await file.exists()) return (held: false, bytes: null);
    final bytes = await file.readAsBytes();
    return (held: true, bytes: bytes.isEmpty ? null : bytes);
  }

  /// An empty file remembers that the source has no such tile. The rename
  /// keeps a write cut short from passing for a tile.
  Future<void> write(SourceTileId id, Uint8List? bytes) =>
      _track(_file(id.z, id.x, id.y), bytes);

  /// How many bytes a tile of ready-made ground has, 0 where the source has no
  /// such tile. Null while it was not fetched.
  Future<int?> groundSize(GroundTileId id) async {
    final stat = await _file(id.z, id.x, id.y).stat();
    return stat.type == FileSystemEntityType.notFound ? null : stat.size;
  }

  /// Blocks on the disk. Null for a tile not fetched as for one the source
  /// does not have.
  Uint8List? readGroundSync(GroundTileId id) {
    final file = _file(id.z, id.x, id.y);
    if (!file.existsSync()) return null;
    final bytes = file.readAsBytesSync();
    return bytes.isEmpty ? null : bytes;
  }

  Future<void> writeGround(GroundTileId id, Uint8List? bytes) =>
      _track(_file(id.z, id.x, id.y), bytes);

  /// As if it had never been fetched.
  Future<void> forgetGround(GroundTileId id) =>
      _file(id.z, id.x, id.y).delete();

  /// Throws the tiles kept here away unless they were fetched while the
  /// source's list of tiles was [list], and remembers it for those to come.
  Future<void> belongTo(Uint8List list) async {
    final digest = sha256.convert(list).toString();
    final mark = File(p.join(folder.path, 'list'));
    if (await mark.exists()) {
      if (await mark.readAsString() == digest) return;
      await delete();
      await folder.create();
    }
    await mark.writeAsString(digest);
  }

  Future<void> _track(File file, Uint8List? bytes) {
    late final Future<void> writing;
    writing = _write(file, bytes).whenComplete(() => _writing.remove(writing));
    _writing.add(writing);
    return writing;
  }

  Future<void> _write(File file, Uint8List? bytes) async {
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
