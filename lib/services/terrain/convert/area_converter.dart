import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:speleoloc/services/terrain/convert/area_conversion.dart';
import 'package:speleoloc/services/terrain/convert/area_plan.dart';
import 'package:speleoloc/services/terrain/convert/converted_tile.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// Fetches the encoded height tile [id] (WebP or PNG), or null when the
/// source has none there. Any other failure must throw: it ends the
/// conversion, where null would turn the place into sea.
typedef LoadSourceTile = Future<Uint8List?> Function(SourceTileId id);

/// Turns the source tiles of an area into its ground and pictures on a
/// worker isolate.
class AreaConverter {
  const AreaConverter({this.parallelLoads = 4});

  /// How many source tiles are asked for at the same time.
  final int parallelLoads;

  /// Starts when listened to and yields the finished tiles in no promised
  /// order. [load] and [onProgress] are called on the caller's isolate.
  ///
  /// The stream is complete only if it ends without an error. An error from
  /// [load] or from a damaged tile is passed on and ends it. Cancelling the
  /// subscription stops the worker at once and asks for no more tiles; loads
  /// already under way finish unheard.
  ///
  /// While the listener is paused no further source tiles are asked for, so
  /// what waits in memory is only what those already here give.
  Stream<ConvertedTile> convert(
    TerrainAreaPlan plan,
    LoadSourceTile load, {
    void Function(int done, int total)? onProgress,
  }) {
    late final _Run run;
    final out = StreamController<ConvertedTile>(
      onListen: () => run.start(),
      onResume: () => run.goOn(),
      onCancel: () => run.stop(),
    );
    run = _Run(plan, load, parallelLoads, onProgress, out);
    return out.stream;
  }
}

/// One conversion under way, seen from the caller's isolate.
class _Run {
  _Run(this._plan, this._load, this._parallel, this._onProgress, this._out)
    : _total = AreaConversion.stepCount(_plan);

  final TerrainAreaPlan _plan;
  final LoadSourceTile _load;
  final int _parallel;
  final void Function(int done, int total)? _onProgress;
  final StreamController<ConvertedTile> _out;
  final int _total;

  // Opened on first use: an open port keeps its isolate alive.
  late final ReceivePort _inbox = ReceivePort();
  Isolate? _worker;
  int _next = 0;
  int _done = 0;

  /// Source tiles sent to the worker that it has not worked through.
  int _atWorker = 0;

  /// Completes when there may be room for another source tile.
  Completer<void> _room = Completer<void>();
  bool _stopped = false;

  Future<void> start() async {
    _inbox.listen(_onMessage);
    try {
      final worker = await Isolate.spawn(
        _work,
        (_inbox.sendPort, _plan),
        onError: _inbox.sendPort,
        debugName: 'terrain conversion',
      );
      if (_stopped) worker.kill(priority: Isolate.immediate);
      _worker = worker;
    } on IsolateSpawnException catch (e, stack) {
      _fail(e, stack);
    }
  }

  void stop() {
    if (_stopped) return;
    _stopped = true;
    _inbox.close();
    _worker?.kill(priority: Isolate.immediate);
    goOn();
    unawaited(_out.close());
  }

  /// Has whoever waits for room look again.
  void goOn() {
    final waited = _room;
    _room = Completer<void>();
    waited.complete();
  }

  void _fail(Object error, StackTrace stack) {
    if (_stopped) return;
    _out.addError(error, stack);
    stop();
  }

  void _onMessage(Object? message) {
    if (_stopped) return;
    switch (message) {
      case final SendPort worker:
        for (var i = 0; i < _parallel; i++) {
          unawaited(_feed(worker));
        }
      case _Step(:final tile):
        _done++;
        if (tile != null) _out.add(tile);
        _onProgress?.call(_done, _total);
        if (_done == _total) stop();
      case _SourceDone():
        _atWorker--;
        goOn();
      case [final Object error, final Object? stack]:
        // What an isolate reports of an uncaught error is text only.
        _fail(RemoteError('$error', '$stack'), StackTrace.fromString('$stack'));
    }
  }

  Future<void> _feed(SendPort worker) async {
    while (!_stopped && _next < _plan.sources.length) {
      // Neither the finished tiles nor the source tiles may pile up, however
      // slow the disk or this phone is.
      if (_out.isPaused || _atWorker >= _parallel) {
        await _room.future;
        continue;
      }
      final id = _plan.sources[_next++];
      try {
        final bytes = await _load(id);
        if (_stopped) return;
        _atWorker++;
        worker.send((id, bytes));
      } catch (e, stack) {
        _fail(e, stack);
      }
    }
  }
}

class _Step {
  const _Step(this.tile);

  final ConvertedTile? tile;
}

/// Says that all tiles that came of one source tile have been sent.
class _SourceDone {
  const _SourceDone();
}

void _work((SendPort, TerrainAreaPlan) start) {
  final (reply, plan) = start;
  final conversion = AreaConversion(plan);
  final inbox = ReceivePort();
  reply.send(inbox.sendPort);
  inbox.listen((message) {
    final (id, bytes) = message as (SourceTileId, Uint8List?);
    conversion.add(id, bytes).forEach((tile) => reply.send(_Step(tile)));
    reply.send(const _SourceDone());
  });
}
