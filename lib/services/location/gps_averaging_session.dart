import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:speleoloc/services/location/gps_quality.dart';
import 'package:speleoloc/services/location/gps_running_average.dart';
import 'package:speleoloc/services/location/location_service.dart';
import 'package:speleoloc/utils/app_logger.dart';

/// State of a [GpsAveragingSession].
enum GpsAveragingStatus {
  /// Not started (or stopped before any fix arrived).
  idle,

  /// Started and waiting for the first fix.
  waitingForFix,

  /// Streaming fixes into the running mean.
  averaging,

  /// Stopped, keeping the mean accumulated so far.
  stopped,

  /// Location services are switched off on the device.
  serviceDisabled,

  /// Location permission was denied.
  permissionDenied,

  /// The position stream failed; see [errorMessage].
  error,
}

/// How a [GpsAveragingSession.start] ended.
enum GpsAveragingStart {
  /// Fixes are being collected.
  started,

  /// Location was not ready or the stream could not start; the reason is
  /// in [GpsAveragingSession.status].
  failed,

  /// [GpsAveragingSession.stop] or [GpsAveragingSession.reset] withdrew the
  /// start before it subscribed. Nothing went wrong, and
  /// [GpsAveragingSession.status] is whatever it was before, so it says
  /// nothing about this start.
  withdrawn,
}

/// A precision point-recording session: streams GPS fixes and folds them
/// into a [GpsRunningAverage], so a stationary capture converges far tighter
/// than any single fix.
///
/// This is the reusable core of the GPS-precision feature, shared by the
/// standalone recorder screen and the map's point placement flow. It owns the
/// readiness check, the subscription and the mean, and notifies listeners on
/// every sample and state change; presentation (cards, bars, pins) is left
/// entirely to the caller.
class GpsAveragingSession extends ChangeNotifier {
  GpsAveragingSession(this._location);

  final LocationService _location;
  final _log = AppLogger.of('GpsAveragingSession');

  StreamSubscription<Position>? _sub;
  GpsRunningAverage _average = GpsRunningAverage();
  GpsAveragingStatus _status = GpsAveragingStatus.idle;
  String? _errorMessage;
  bool _disposed = false;

  GpsAveragingStatus get status => _status;

  /// Technical description of the failure behind [GpsAveragingStatus.error].
  /// It can quote platform internals, so it is for logs and diagnostics;
  /// screens word the failure themselves.
  String? get errorMessage => _errorMessage;

  /// Whether fixes are currently being collected.
  bool get isRunning => _sub != null;

  int get sampleCount => _average.sampleCount;

  /// Whether at least one fix has been folded into the mean.
  bool get hasFix => _average.sampleCount > 0;

  double? get latitude => _average.latitude;
  double? get longitude => _average.longitude;
  double? get altitude => _average.altitude;
  double? get accuracyMeters => _average.accuracyMeters;
  Position? get lastPosition => _average.lastPosition;

  /// Rating of the best accuracy seen so far, for a quality indicator.
  GpsQuality get quality => GpsQuality.fromAccuracy(_average.accuracyMeters);

  /// Checks readiness, then starts folding fixes into a **fresh** mean.
  ///
  /// Restarting discards the previous mean so two separate captures never
  /// blend. On a readiness failure the reason is reported through
  /// [status]; a start cut short by [stop] or [reset] leaves [status]
  /// untouched.
  Future<GpsAveragingStart> start() {
    final inFlight = _starting;
    // A start that [stop] already withdrew will not subscribe, so a new
    // request must queue behind it instead of joining it.
    if (inFlight != null && _startingGeneration == _generation) {
      return inFlight;
    }
    final generation = _generation;
    final run = inFlight == null
        ? _start(generation)
        : inFlight.then((_) => _start(generation));
    late final Future<GpsAveragingStart> tracked;
    tracked = run.whenComplete(() {
      if (identical(_starting, tracked)) _starting = null;
    });
    _starting = tracked;
    _startingGeneration = generation;
    return tracked;
  }

  Future<GpsAveragingStart>? _starting;
  int _startingGeneration = 0;

  /// Bumped by every [stop], so a start still waiting on the platform (a
  /// permission prompt can hold it for a long time) can tell the caller
  /// has since asked for the session to end.
  int _generation = 0;

  Future<GpsAveragingStart> _start(int generation) async {
    // A stream that reported an error is still subscribed but delivers
    // nothing useful; starting again must replace it, not keep it.
    if (_status == GpsAveragingStatus.error) {
      await _dropSubscription();
      if (_disposed || generation != _generation) {
        return GpsAveragingStart.withdrawn;
      }
    }
    if (isRunning) return GpsAveragingStart.started;
    _errorMessage = null;
    _average = GpsRunningAverage();

    try {
      final readiness = await _location.ensureReady();
      if (_disposed || generation != _generation) {
        return GpsAveragingStart.withdrawn;
      }
      switch (readiness) {
        case LocationReadiness.serviceDisabled:
          _setStatus(GpsAveragingStatus.serviceDisabled);
          return GpsAveragingStart.failed;
        case LocationReadiness.permissionDenied:
        case LocationReadiness.permissionDeniedForever:
          _setStatus(GpsAveragingStatus.permissionDenied);
          return GpsAveragingStart.failed;
        case LocationReadiness.ready:
          break;
      }

      // Unfiltered stream on purpose: a distance filter would starve a
      // stationary averaging session of the very samples it averages.
      _sub = _location.positionStream().listen(
        _onPosition,
        onError: (Object e, StackTrace st) {
          _log.warning('Position stream error', e, st);
          if (_disposed) return;
          _errorMessage = e.toString();
          _setStatus(GpsAveragingStatus.error);
        },
      );
      _setStatus(GpsAveragingStatus.waitingForFix);
      return GpsAveragingStart.started;
    } catch (e, st) {
      _log.warning('Failed to start GPS averaging', e, st);
      if (_disposed || generation != _generation) {
        return GpsAveragingStart.withdrawn;
      }
      _errorMessage = e.toString();
      _setStatus(GpsAveragingStatus.error);
      return GpsAveragingStart.failed;
    }
  }

  /// Stops collecting fixes but keeps the mean accumulated so far.
  ///
  /// Also withdraws a [start] that has not subscribed yet, so a stop that
  /// arrives while the permission prompt is open is not undone when the
  /// prompt is answered.
  Future<void> stop() async {
    _generation++;
    if (_sub == null) return;
    await _dropSubscription();
    if (_disposed) return;
    _setStatus(hasFix ? GpsAveragingStatus.stopped : GpsAveragingStatus.idle);
  }

  /// Stops and clears the mean, returning to [GpsAveragingStatus.idle].
  Future<void> reset() async {
    await stop();
    if (_disposed) return;
    _average = GpsRunningAverage();
    _errorMessage = null;
    _setStatus(GpsAveragingStatus.idle);
  }

  Future<void> _dropSubscription() async {
    final sub = _sub;
    _sub = null;
    await sub?.cancel();
  }

  void _onPosition(Position position) {
    if (_disposed) return;
    _average.add(position);
    _status = GpsAveragingStatus.averaging;
    notifyListeners();
  }

  void _setStatus(GpsAveragingStatus status) {
    _status = status;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_sub?.cancel());
    _sub = null;
    super.dispose();
  }
}
