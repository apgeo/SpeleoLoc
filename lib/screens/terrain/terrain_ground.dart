import 'dart:async';

import 'package:speleoloc/services/cave_geometry/cave_placement.dart';
import 'package:speleoloc/services/terrain/areas/stored_terrain_tiles.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_store.dart';
import 'package:speleoloc/services/terrain/areas/terrain_grid.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/serial_queue.dart';

/// The ground on this phone for as long as a 3D view draws it: opened, opened
/// anew whenever an area comes or goes, and closed again.
class TerrainGround {
  TerrainGround(
    this._store, {
    required WorldPoint? Function() place,
    required Future<void> Function() onChanged,
  }) : _place = place,
       _onChanged = onChanged {
    _changes = _store.changes.listen((_) => unawaited(_reopen()));
  }

  static final _log = AppLogger.of('TerrainGround');

  final TerrainAreaStore _store;

  /// Whose square decides from which source ground is drawn, where there is
  /// more than one. The two are never joined: each has its own heights.
  final WorldPoint? Function() _place;

  /// Completes once nothing draws the tiles held before any more. They are
  /// closed then: closed earlier, a tile still asked of them is never
  /// answered.
  final Future<void> Function() _onChanged;
  late final StreamSubscription<void> _changes;

  /// Two openings at once would leave one of them open for good.
  final _queue = SerialQueue();
  bool _disposed = false;

  /// Null when there is no ground of that place on this phone, or it was not
  /// opened yet.
  StoredTerrainTiles? get tiles => _tiles;
  StoredTerrainTiles? _tiles;

  /// Opens what there is now. Throws when an area file cannot be read.
  Future<void> open() => _queue.add(() async {
    if (_disposed) return;
    final place = _place();
    final cell = place == null
        ? null
        : TerrainGrid.cellAt(place.latitude, place.longitude);
    final next = cell == null ? null : await _store.openAt(cell);
    final before = _tiles;
    if (_disposed ||
        (next == null && before == null) ||
        (next != null && next.setId == before?.setId)) {
      await next?.close();
      return;
    }
    _tiles = next;
    if (before == null) {
      unawaited(_onChanged());
      return;
    }
    await _onChanged();
    await before.close();
  });

  Future<void> _reopen() async {
    try {
      await open();
    } on Exception catch (e, st) {
      // What is open stays open.
      _log.warning('the changed terrain areas could not be opened', e, st);
    }
  }

  bool covers(WorldPoint at) {
    final cell = TerrainGrid.cellAt(at.latitude, at.longitude);
    return cell != null &&
        (_tiles?.areas.contains(TerrainGrid.boundsOf(cell)) ?? false);
  }

  Future<void> dispose() async {
    _disposed = true;
    await _changes.cancel();
    final last = _tiles;
    _tiles = null;
    await last?.close();
  }
}
