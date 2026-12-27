import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:speleoloc/services/terrain/areas/download_cancel.dart';
import 'package:speleoloc/services/terrain/areas/server_ground.dart';
import 'package:speleoloc/services/terrain/areas/server_ground_downloader.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_downloader.dart';
import 'package:speleoloc/services/terrain/areas/terrain_download_problem.dart';
import 'package:speleoloc/services/terrain/areas/terrain_network_gate.dart';
import 'package:speleoloc/services/terrain/areas/terrain_source.dart';
import 'package:speleoloc/services/terrain/convert/fine_ground_part.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/utils/app_logger.dart';

enum TerrainDownloadState { waiting, running, done, failed }

/// One area in the list of downloads.
class TerrainAreaDownload {
  TerrainAreaDownload._(
    this.cell, {
    this.part,
    this.ground,
    Set<TerrainAreaKey> replaced = const {},
    bool withSquare = false,
  }) : _replaced = replaced,
       _withSquare = withSquare;

  final GroundTileId cell;

  /// The part of [cell] that finer ground is fetched for; null for the cell's
  /// own ground.
  final FineGroundPart? part;

  /// The ready-made ground it is copied from; null for the open service.
  final ServerGround? ground;

  /// Older copies of [cell] that go once this one is there.
  final Set<TerrainAreaKey> _replaced;

  String get sourceId => ground?.sourceId ?? TerrainSource.id;

  /// The cell was asked for together with [part], because it is not on the
  /// phone. Finer ground is drawn only over its square's, so without that it
  /// would cost the caver data and show nothing.
  final bool _withSquare;
  final _cancel = DownloadCancel();

  TerrainDownloadState get state => _state;
  TerrainDownloadState _state = TerrainDownloadState.waiting;

  /// From 0 to 1.
  double get progress => _percent / 100;
  int _percent = 0;

  /// Why it [TerrainDownloadState.failed], else null.
  TerrainDownloadProblem? get problem => _problem;
  TerrainDownloadProblem? _problem;

  /// It is done, and the source has no finer ground there.
  bool get foundNothing => _foundNothing;
  bool _foundNothing = false;

  bool get isPending =>
      _state == TerrainDownloadState.waiting ||
      _state == TerrainDownloadState.running;
}

/// Downloads areas one after another, whichever screen asked for them, and
/// goes on when that screen is left. Only while the app is open: the screen
/// is kept on so that it stays open.
class TerrainAreaDownloads extends ChangeNotifier {
  TerrainAreaDownloads({
    required TerrainAreaDownloader downloader,
    required ServerGroundDownloader serverDownloader,
    required TerrainNetworkGate network,
    required Future<void> Function(bool on) keepScreenOn,
  }) : _downloader = downloader,
       _serverDownloader = serverDownloader,
       _network = network,
       _keepScreenOn = keepScreenOn;

  final TerrainAreaDownloader _downloader;
  final ServerGroundDownloader _serverDownloader;
  final TerrainNetworkGate _network;
  final Future<void> Function(bool on) _keepScreenOn;

  static final _log = AppLogger.of('TerrainAreaDownloads');

  final List<TerrainAreaDownload> _items = [];
  bool _running = false;
  bool _mayCost = false;
  bool _disposed = false;

  /// In the order they are fetched, the finished and failed ones included
  /// until [clear] or the next [start].
  List<TerrainAreaDownload> get items => List.unmodifiable(_items);

  bool get isRunning => _running;

  /// Of all [items] together, from 0 to 1.
  double get progress => _items.isEmpty
      ? 0
      : _items.fold(0.0, (sum, item) => sum + item.progress) / _items.length;

  /// The download of the cell's own ground, whichever source it is from; one
  /// under way before one that has ended.
  TerrainAreaDownload? of(GroundTileId cell) {
    TerrainAreaDownload? found;
    for (final item in _items) {
      if (item.cell != cell || item.part != null) continue;
      if (item.isPending) return item;
      found = item;
    }
    return found;
  }

  TerrainAreaDownload? _find(
    GroundTileId cell,
    FineGroundPart? part,
    String sourceId,
  ) {
    for (final item in _items) {
      if (item.cell == cell && item.part == part && item.sourceId == sourceId) {
        return item;
      }
    }
    return null;
  }

  /// Adds [cells], from [ground] or else from the open service, and after them
  /// the finer ground of [parts], which only that service has, to what is
  /// being downloaded. A part whose own cell is among [cells] is downloaded
  /// only if that is. Those already under way stay as they are. [mayCost]
  /// says the caver agreed to a network that may cost money; without it such a
  /// network stops the download. The areas [replaced] go once the new ones of
  /// their cells are there.
  void start(
    Iterable<GroundTileId> cells, {
    Iterable<FineGroundPart> parts = const [],
    ServerGround? ground,
    Set<TerrainAreaKey> replaced = const {},
    required bool mayCost,
  }) {
    // What was agreed to for the areas under way still holds.
    _mayCost = mayCost || (_running && _mayCost);
    if (!_running) _items.clear();
    final squares = cells.toSet();
    for (final item in [
      for (final cell in squares)
        TerrainAreaDownload._(
          cell,
          ground: ground,
          replaced: {
            for (final key in replaced)
              if (key.cell == cell) key,
          },
        ),
      for (final part in parts)
        TerrainAreaDownload._(
          part.cell,
          part: part,
          withSquare: ground == null && squares.contains(part.cell),
        ),
    ]) {
      final earlier = _find(item.cell, item.part, item.sourceId);
      if (earlier?.isPending ?? false) continue;
      _items
        ..remove(earlier)
        ..add(item);
    }
    notifyListeners();
    if (!_running) unawaited(_run());
  }

  /// Takes [item] off the list, stopping it if it is under way, and with a
  /// square the finer ground that was asked for together with it.
  void cancel(TerrainAreaDownload item) {
    for (final gone in [item, if (item.isPending) ..._waitingFor(item)]) {
      gone._cancel.cancel();
      _items.remove(gone);
    }
    notifyListeners();
  }

  /// The finer ground that is of no use without [square].
  List<TerrainAreaDownload> _waitingFor(TerrainAreaDownload square) => [
    if (square.part == null && square.ground == null)
      for (final item in _items)
        if (item.cell == square.cell && item._withSquare && item.isPending)
          item,
  ];

  /// Stops the download of [cell] from the source [sourceId], and of finer
  /// ground on it, where it is waiting or under way. Before its area is
  /// deleted, which would otherwise come back.
  void cancelCell(GroundTileId cell, {String sourceId = TerrainSource.id}) {
    for (final item in items) {
      if (item.cell == cell && item.sourceId == sourceId && item.isPending) {
        cancel(item);
      }
    }
  }

  /// The same for the finer ground of [part] alone.
  void cancelPart(FineGroundPart part) {
    final item = _find(part.cell, part, TerrainSource.id);
    if (item != null && item.isPending) cancel(item);
  }

  void cancelAll() {
    for (final item in _items) {
      if (item.isPending) item._cancel.cancel();
    }
    _items.removeWhere((item) => item.isPending);
    notifyListeners();
  }

  /// Forgets the finished and the failed ones.
  void clear() {
    _items.removeWhere((item) => !item.isPending);
    notifyListeners();
  }

  Future<void> _run() async {
    _running = true;
    await _setScreenOn(true);
    try {
      for (var item = _next(); item != null; item = _next()) {
        final problem = await _download(item);
        if (problem == null) continue;
        final reach = _reachOf(problem);
        final useless = _waitingFor(item);
        for (final other in _items) {
          if (!other.isPending) continue;
          if (reach == _Reach.all ||
              (reach == _Reach.source && other.sourceId == item.sourceId) ||
              useless.contains(other)) {
            _fail(other, problem);
          }
        }
        _notify();
      }
    } finally {
      _running = false;
      await _setScreenOn(false);
      _notify();
    }
  }

  TerrainAreaDownload? _next() {
    if (_disposed) return null;
    for (final item in _items) {
      if (item._state == TerrainDownloadState.waiting) return item;
    }
    return null;
  }

  /// Null when [item] arrived or was cancelled.
  Future<TerrainDownloadProblem?> _download(TerrainAreaDownload item) async {
    item._state = TerrainDownloadState.running;
    _notify();
    try {
      if (await _network.current() == TerrainNetwork.none) {
        throw const TerrainDownloadException(TerrainDownloadProblem.offline);
      }
      await _checkCost();
      final found = await _fetch(item);
      item
        .._state = TerrainDownloadState.done
        .._foundNothing = !found
        .._percent = 100;
      _notify();
      return null;
    } catch (e, st) {
      final problem = e is TerrainDownloadException
          ? e.problem
          : TerrainDownloadProblem.storage;
      if (item._cancel.isCancelled) return null;
      _log.warning('A terrain area was not downloaded', e, st);
      _fail(item, problem);
      return problem;
    }
  }

  /// Whether there was any ground.
  Future<bool> _fetch(TerrainAreaDownload item) async {
    void onProgress(int done, int total) {
      final percent = done * 100 ~/ total;
      if (percent == item._percent) return;
      item._percent = percent;
      _notify();
    }

    // The phone may leave the Wi-Fi at any time, so the cost is asked about as
    // it goes. That there is no network for a moment does not end the
    // download: it tries again.
    if (item.ground case final ground?) {
      await _serverDownloader.download(
        ground,
        item.cell,
        replaced: item._replaced,
        cancel: item._cancel,
        mayFetch: _checkCost,
        onProgress: onProgress,
      );
      return true;
    }
    return _downloader.download(
      item.cell,
      part: item.part,
      cancel: item._cancel,
      mayFetch: _checkCost,
      onProgress: onProgress,
    );
  }

  Future<void> _checkCost() async {
    if (await _network.current() == TerrainNetwork.ask && !_mayCost) {
      throw const TerrainDownloadException(TerrainDownloadProblem.needsWifi);
    }
  }

  static void _fail(TerrainAreaDownload item, TerrainDownloadProblem problem) {
    item
      .._state = TerrainDownloadState.failed
      .._percent = 0
      .._problem = problem;
  }

  /// Which other downloads would meet the same problem.
  static _Reach _reachOf(TerrainDownloadProblem problem) => switch (problem) {
    TerrainDownloadProblem.offline ||
    TerrainDownloadProblem.needsWifi ||
    TerrainDownloadProblem.diskFull => _Reach.all,
    TerrainDownloadProblem.busy ||
    TerrainDownloadProblem.service => _Reach.source,
    TerrainDownloadProblem.damaged ||
    TerrainDownloadProblem.faulty ||
    TerrainDownloadProblem.lessThanKept ||
    TerrainDownloadProblem.groundGone ||
    TerrainDownloadProblem.storage ||
    TerrainDownloadProblem.cancelled => _Reach.one,
  };

  Future<void> _setScreenOn(bool on) async {
    try {
      await _keepScreenOn(on);
    } on Exception catch (e, st) {
      // The download works without it, as long as the caver watches it.
      _log.warning('The screen could not be kept on', e, st);
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final item in _items) {
      item._cancel.cancel();
    }
    super.dispose();
  }
}

enum _Reach { all, source, one }
