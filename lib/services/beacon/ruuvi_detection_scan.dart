import 'dart:async';

import 'package:speleoloc/services/ruuvi/ruuvi_scan_service.dart';
import 'package:speleoloc/utils/serial_queue.dart';

/// Detection's one subscription to the shared Ruuvi scan: held open on
/// screen, opened in bursts off screen.
///
/// The Ruuvi scan has no AltBeacon-style duty cycle, so a burst subscribes
/// (which starts the shared scan) for its length and lets go until the next
/// one. Every change, whether a mode asked for or a burst beginning or
/// ending, is applied one at a time against the mode as it stands then.
/// Requests that overlap so end in the last one, a burst timer left from an
/// earlier mode cannot cut the current burst short, and a subscription
/// never opens while the previous one is still closing.
class RuuviDetectionScan {
  RuuviDetectionScan({
    required Stream<RuuviSighting> Function() sightings,
    required void Function(RuuviSighting sighting) onSighting,
    required void Function(Object error, StackTrace stack) onError,
  }) : _sightings = sightings,
       _onSighting = onSighting,
       _onError = onError;

  final Stream<RuuviSighting> Function() _sightings;
  final void Function(RuuviSighting sighting) _onSighting;
  final void Function(Object error, StackTrace stack) _onError;

  final SerialQueue _changes = SerialQueue();
  _Mode _mode = _Mode.off;
  Duration? _every;
  Duration? _burst;
  bool _inBurst = false;
  Timer? _burstTicks;
  Timer? _burstEnd;
  StreamSubscription<RuuviSighting>? _sub;

  Future<void> off() => _request(_Mode.off);

  Future<void> continuous() => _request(_Mode.continuous);

  /// One [burst] every [every]. An interval no longer than a burst leaves
  /// nothing to pause: the scan then runs continuously, rather than being
  /// cut at each burst's end and left off until the tick after.
  Future<void> bursts({required Duration every, required Duration burst}) =>
      every > burst
      ? _request(_Mode.bursts, every: every, burst: burst)
      : _request(_Mode.continuous);

  /// Asking again for the mode already running changes nothing, so the
  /// burst cycle is not restarted by every registration update.
  Future<void> _request(_Mode mode, {Duration? every, Duration? burst}) {
    if (mode != _mode || every != _every || burst != _burst) {
      _mode = mode;
      _every = every;
      _burst = burst;
      _burstTicks?.cancel();
      _burstTicks = null;
      _burstEnd?.cancel();
      _burstEnd = null;
      _inBurst = false;
      if (every != null && burst != null) {
        _burstTicks = Timer.periodic(every, (_) => _beginBurst(burst));
        _beginBurst(burst);
      }
    }
    return _changes.add(_apply);
  }

  void _beginBurst(Duration burst) {
    _inBurst = true;
    _burstEnd?.cancel();
    _burstEnd = Timer(burst, () {
      _burstEnd = null;
      _inBurst = false;
      unawaited(_changes.add(_apply));
    });
    unawaited(_changes.add(_apply));
  }

  Future<void> _apply() async {
    final wanted = switch (_mode) {
      _Mode.off => false,
      _Mode.continuous => true,
      _Mode.bursts => _inBurst,
    };
    final sub = _sub;
    try {
      if (wanted && sub == null) {
        _sub = _sightings().listen(_onSighting, onError: _onError);
      } else if (!wanted && sub != null) {
        _sub = null;
        await sub.cancel();
      }
    } catch (e, st) {
      _onError(e, st);
    }
  }
}

enum _Mode { off, continuous, bursts }
