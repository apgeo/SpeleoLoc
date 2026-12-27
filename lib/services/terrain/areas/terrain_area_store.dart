import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:collection/collection.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/services/terrain/areas/download_cancel.dart';
import 'package:speleoloc/services/terrain/areas/drawn_ground.dart';
import 'package:speleoloc/services/terrain/areas/ground_detail.dart';
import 'package:speleoloc/services/terrain/areas/source_tile_cache.dart';
import 'package:speleoloc/services/terrain/areas/stored_terrain_tiles.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_file.dart';
import 'package:speleoloc/services/terrain/areas/terrain_source.dart';
import 'package:speleoloc/services/terrain/areas/told_height_offsets.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/clock.dart';

/// The ground areas on this phone, one file each, in a folder that nothing
/// copies off the phone.
class TerrainAreaStore {
  TerrainAreaStore(
    this._directory, {
    Clock clock = const SystemClock(),
    this.keepUnfinished = const Duration(days: 7),
  }) : _clock = clock;

  final Future<Directory> Function() _directory;
  final Clock _clock;

  /// How long the tiles of an unfinished area wait to be gone on with. Later
  /// the source may have newer ones, and the two do not fit together.
  final Duration keepUnfinished;

  static const String _areaPart = '.part';
  static const String _tilesPart = '.tiles.part';

  static final _log = AppLogger.of('TerrainAreaStore');
  final _changes = StreamController<void>.broadcast();

  /// Names of the drafts being worked on now, which [sweep] leaves alone.
  final Set<String> _inFlight = {};

  /// Emits after an area came, was replaced or was deleted.
  Stream<void> get changes => _changes.stream;

  void dispose() => unawaited(_changes.close());

  Future<Directory> _ensureDirectory() async =>
      (await _directory()).create(recursive: true);

  /// Every area file, also those to be downloaded again.
  Future<List<TerrainArea>> list() async =>
      _listIn((await _ensureDirectory()).path);

  static Future<List<TerrainArea>> _listIn(String folder) =>
      Isolate.run(() => _listSync(folder));

  static List<TerrainArea> _listSync(String folder) {
    final told = ToldHeightOffsets(folder).readSync();
    final areas = <TerrainArea>[];
    for (final entity in Directory(folder).listSync(followLinks: false)) {
      final key = TerrainAreaKey.ofFileName(p.basename(entity.path));
      if (key == null || entity is! File) continue;
      final info = TerrainAreaFile.inspect(entity.path, key);
      areas.add(
        TerrainArea(
          key: key,
          path: entity.path,
          sizeBytes: entity.lengthSync(),
          info: switch (told[key.sourceId]) {
            final offset? => info?.countingFrom(offset),
            null => info,
          },
        ),
      );
    }
    areas.sort((a, b) => a.key.fileName.compareTo(b.key.fileName));
    return areas;
  }

  /// Takes over how much higher than from sea level the ground of each source
  /// counts, by its id, as its installation says now. From then on the areas
  /// on the phone count so too, with the installation out of reach as well.
  Future<void> tellHeightOffsets(Map<String, double> told) async {
    if (told.isEmpty) return;
    final folder = (await _ensureDirectory()).path;
    if (await Isolate.run(() => _keepOffsets(folder, told))) _emit();
  }

  /// Whether an area on the phone counts otherwise than before.
  static bool _keepOffsets(String folder, Map<String, double> told) {
    final file = ToldHeightOffsets(folder);
    final before = file.readSync(), areas = _listSync(folder);
    final onPhone = {for (final area in areas) area.key.sourceId};
    final now = {
      for (final MapEntry(:key, :value) in before.entries)
        if (onPhone.contains(key)) key: value,
      ...told,
    };
    if (const MapEquality<String, double>().equals(before, now)) return false;
    file.writeSync(now);
    return areas.any((area) {
      final offset = told[area.key.sourceId], info = area.info;
      return offset != null && info != null && info.heightOffsetM != offset;
    });
  }

  /// How much ground the area [key] has in its square; null where there is no
  /// such area, or it is damaged, so that any other is better.
  Future<GroundDetail?> detailOf(TerrainAreaKey key) async {
    final path = p.join((await _ensureDirectory()).path, key.fileName);
    return Isolate.run(() => TerrainAreaFile.detailAt(path, key));
  }

  /// The usable areas of one source as one set of tiles, or null when there
  /// are none. Finer ground counts only where its cell is there too: without
  /// the levels between, the view would jump from far too coarse to fine. The caller closes it, and opens another after [changes].
  ///
  /// An area found to be damaged while it is read is listed as damaged from
  /// then on, which is a change too, but one that leaves the set, and its id,
  /// as they are.
  Future<StoredTerrainTiles?> open({
    String sourceId = TerrainSource.id,
  }) async => _open(await list(), sourceId);

  /// The same for the source whose ground is drawn at [cell]; null where there
  /// is none.
  Future<StoredTerrainTiles?> openAt(GroundTileId cell) async {
    final all = await list();
    final drawn = all.drawnAt(cell);
    return drawn == null ? null : _open(all, drawn.key.sourceId);
  }

  Future<StoredTerrainTiles?> _open(
    List<TerrainArea> all,
    String sourceId,
  ) async {
    final areas = [
      for (final area in all)
        if (area.isUsable && area.key.sourceId == sourceId) area,
    ];
    final cells = {
      for (final area in areas)
        if (area.isUsableCell) area.key.cell,
    };
    if (cells.isEmpty) return null;
    return StoredTerrainTiles.open([
      for (final area in areas)
        if (area.isUsableCell ||
            (cells.contains(area.key.cell) && !area.isKnownEmpty))
          area,
    ], onDamaged: (area) => unawaited(_markDamaged(area)));
  }

  Future<void> _markDamaged(TerrainArea area) async {
    _log.warning('A tile of a terrain area could not be read');
    try {
      if (await _markFile(area.key, area.path, area.info!.created)) _emit();
    } catch (e, st) {
      _log.warning('A damaged terrain area could not be marked', e, st);
    }
  }

  /// False when it is marked already, or when another file has taken the
  /// place of the one that was read.
  static Future<bool> _markFile(
    TerrainAreaKey key,
    String path,
    DateTime created,
  ) => Isolate.run(() {
    final now = TerrainAreaFile.inspect(path, key);
    if (now == null || now.damaged || now.created != created) return false;
    TerrainAreaFile.markDamaged(path);
    return true;
  });

  /// Deletes an area, and with a cell's ground the finer ground on it, which
  /// is of no use alone. A view that has it open goes on reading it until it
  /// closes. One that is already gone is not an error. One that is being
  /// downloaded again comes back unless that download is cancelled first.
  Future<void> delete(TerrainAreaKey key) async {
    final folder = await _ensureDirectory();
    try {
      if (key.part == null) {
        // Listed first: a file is not to go from under the listing.
        for (final entity in await folder.list(followLinks: false).toList()) {
          final other = TerrainAreaKey.ofFileName(p.basename(entity.path));
          if (other?.part != null &&
              other!.cell == key.cell &&
              other.sourceId == key.sourceId) {
            await entity.delete();
          }
        }
      }
      final file = File(p.join(folder.path, key.fileName));
      if (await file.exists()) await file.delete();
    } finally {
      _emit();
    }
  }

  void _emit() {
    if (!_changes.isClosed) _changes.add(null);
  }

  /// Makes room for one new area: tiles kept of any other unfinished one go,
  /// so that never more than one is lying about.
  Future<TerrainAreaDraft> beginDraft(TerrainAreaKey key) async {
    final folder = await _ensureDirectory();
    final draft = TerrainAreaDraft._(
      this,
      key,
      areaPath: p.join(folder.path, '${key.fileName}$_areaPart'),
      tiles: SourceTileCache(
        Directory(p.join(folder.path, '${key.fileName}$_tilesPart')),
      ),
    );
    if (!_inFlight.add(key.fileName)) {
      throw StateError('$key is being made already');
    }
    try {
      await _removeDrafts(folder);
      await draft.tiles.folder.create();
    } catch (_) {
      _inFlight.remove(key.fileName);
      rethrow;
    }
    return draft;
  }

  /// Removes what downloads the app did not live to finish left behind,
  /// except the tiles of the latest, which may still be gone on with. Never
  /// throws: what is not removed now is looked at again next time.
  Future<void> sweep() async {
    try {
      final folder = await _directory();
      if (!await folder.exists()) return;
      Directory? latest;
      var latestAt = _clock.now().subtract(keepUnfinished);
      await for (final entity in folder.list(followLinks: false)) {
        if (entity is! Directory || !entity.path.endsWith(_tilesPart)) continue;
        final changed = (await entity.stat()).modified;
        if (changed.isAfter(latestAt)) {
          latest = entity;
          latestAt = changed;
        }
      }
      await _removeDrafts(folder, keep: latest?.path);
    } catch (e, st) {
      _log.warning('Unfinished terrain areas could not be swept', e, st);
    }
  }

  Future<void> _removeDrafts(Directory folder, {String? keep}) async {
    await for (final entity in folder.list(followLinks: false)) {
      final name = p.basename(entity.path);
      if (!name.endsWith(_areaPart) || entity.path == keep) continue;
      if (_inFlight.any(name.startsWith)) continue;
      try {
        await entity.delete(recursive: true);
      } on FileSystemException catch (e) {
        _log.fine('could not delete an unfinished area', e);
      }
    }
  }

  static Future<bool> _isWhole(String path, TerrainAreaKey key) => Isolate.run(
    () => TerrainAreaFile.inspect(path, key, thorough: true) != null,
  );
}

/// An area being made. Its file takes the area's name only when it is whole,
/// so an area being replaced stays usable until then.
class TerrainAreaDraft {
  TerrainAreaDraft._(
    this._store,
    this.key, {
    required this.areaPath,
    required this.tiles,
  });

  final TerrainAreaStore _store;
  final TerrainAreaKey key;

  /// Where the new area's file is to be written.
  final String areaPath;

  /// The height tiles fetched for it, now or by an earlier attempt.
  final SourceTileCache tiles;

  /// Puts the finished and closed file in the area's place. False when it
  /// does not read back whole, or [cancel] came first; nothing has changed
  /// then.
  Future<bool> publish(DownloadCancel cancel) async {
    if (!await TerrainAreaStore._isWhole(areaPath, key)) return false;
    // Nothing may come between these two: an area deleted by the caver, who
    // cancels its download first, would come back.
    if (cancel.isCancelled) return false;
    File(areaPath).renameSync(p.join(p.dirname(areaPath), key.fileName));
    // The area is there from here on, whatever becomes of its tiles.
    _store._emit();
    await discardTiles();
    return true;
  }

  /// Deletes the fetched tiles. Never throws: what cannot be deleted now is
  /// swept later.
  Future<void> discardTiles() async {
    try {
      await tiles.delete();
    } on FileSystemException catch (e) {
      TerrainAreaStore._log.warning('could not delete fetched tiles', e);
    }
  }

  /// To be called in every case, after [publish] or instead of it. Leaves
  /// only the fetched tiles behind, if any.
  Future<void> end() async {
    try {
      final file = File(areaPath);
      if (await file.exists()) await file.delete();
      await tiles.deleteIfEmpty();
    } on FileSystemException catch (e) {
      TerrainAreaStore._log.fine('could not delete an unfinished area', e);
    } finally {
      _store._inFlight.remove(key.fileName);
    }
  }
}
