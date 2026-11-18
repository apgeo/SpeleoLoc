import 'package:geolocator/geolocator.dart';

/// Running mean over a stream of GPS fixes, each weighted by the inverse
/// square of the accuracy it reports: latitude and longitude over every
/// sample, altitude over the samples that report one, plus the best
/// (smallest) reported accuracy. Averaging a stationary stream converges
/// considerably tighter than any single fix, which is why both the GPS
/// recorder and the map placement flow capture points through this instead
/// of one-shot fixes.
///
/// Weighting keeps a few poor fixes — the first ones before a lock, or
/// those taken under the overhang of a cave mouth — from pulling the mean
/// of many good ones. A fix that reports no accuracy counts only while no
/// fix has reported one.
///
/// The accuracy given is still the best single fix's, not one derived from
/// the weights: successive fixes share most of their error, so a combined
/// figure would claim more than the mean is worth.
class GpsRunningAverage {
  int _samples = 0;
  final _latitude = _WeightedMean();
  final _longitude = _WeightedMean();
  final _altitude = _WeightedMean();
  double _bestAccuracy = double.infinity;
  Position? _last;

  void add(Position position) {
    _samples += 1;
    _latitude.add(position.latitude, position.accuracy);
    _longitude.add(position.longitude, position.accuracy);
    if (hasAltitude(position)) {
      _altitude.add(position.altitude, position.altitudeAccuracy);
    }
    if (position.accuracy > 0 && position.accuracy < _bestAccuracy) {
      _bestAccuracy = position.accuracy;
    }
    _last = position;
  }

  /// geolocator reports a fix without altitude (network fixes before GPS
  /// lock, iOS fixes with no vertical accuracy) as 0.0 m with 0.0 accuracy,
  /// not as NaN. Only that pair counts as missing: Android before API 26
  /// never reports a vertical accuracy, and its altitudes are real.
  static bool hasAltitude(Position position) =>
      !position.altitude.isNaN &&
      !(position.altitude == 0 && position.altitudeAccuracy == 0);

  int get sampleCount => _samples;

  double? get latitude => _latitude.value;

  double? get longitude => _longitude.value;

  double? get altitude => _altitude.value;

  /// Best accuracy seen so far, falling back to the last fix's value when
  /// no sample reported a positive accuracy.
  double? get accuracyMeters =>
      _bestAccuracy.isFinite ? _bestAccuracy : _last?.accuracy;

  Position? get lastPosition => _last;
}

/// An inverse-variance weighted mean, falling back to the plain mean of
/// every value while none came with a usable accuracy.
class _WeightedMean {
  double _weightedSum = 0;
  double _weights = 0;
  double _plainSum = 0;
  int _count = 0;

  void add(double value, double accuracy) {
    _plainSum += value;
    _count += 1;
    if (accuracy.isFinite && accuracy > 0) {
      final weight = 1 / (accuracy * accuracy);
      _weightedSum += value * weight;
      _weights += weight;
    }
  }

  double? get value {
    if (_weights > 0) return _weightedSum / _weights;
    return _count == 0 ? null : _plainSum / _count;
  }
}
