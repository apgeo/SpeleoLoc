import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:speleoloc/services/location/gps_running_average.dart';

/// A fix that says it is ten times less precise counts a hundred times less:
/// one poor fix from a cave mouth should not drag the mean of good ones.
void main() {
  Position fix(
    double lat, {
    double accuracy = 5,
    double altitude = 100,
    double altitudeAccuracy = 3,
  }) => Position(
    latitude: lat,
    longitude: 22,
    timestamp: DateTime.fromMillisecondsSinceEpoch(0),
    accuracy: accuracy,
    altitude: altitude,
    altitudeAccuracy: altitudeAccuracy,
    heading: 0,
    headingAccuracy: 0,
    speed: 0,
    speedAccuracy: 0,
  );

  test('weights each fix by its reported precision', () {
    final average = GpsRunningAverage()
      ..add(fix(45.0, accuracy: 5))
      ..add(fix(45.001, accuracy: 50));

    // 1/25 against 1/2500: the poor fix moves the mean by 1/101 of the gap.
    expect(average.latitude, closeTo(45.0 + 0.001 / 101, 1e-9));
    expect(average.sampleCount, 2);
  });

  test('a fix with no reported accuracy counts only while none has one', () {
    final unknownOnly = GpsRunningAverage()
      ..add(fix(45.0, accuracy: 0))
      ..add(fix(45.002, accuracy: 0));
    expect(unknownOnly.latitude, closeTo(45.001, 1e-9));

    final mixed = GpsRunningAverage()
      ..add(fix(46.0, accuracy: 0))
      ..add(fix(45.0, accuracy: 5));
    expect(mixed.latitude, closeTo(45.0, 1e-9));
  });

  test('weights altitude by vertical accuracy', () {
    final average = GpsRunningAverage()
      ..add(fix(45, altitude: 1000, altitudeAccuracy: 2))
      ..add(fix(45, altitude: 1101, altitudeAccuracy: 20));

    expect(average.altitude, closeTo(1001, 1e-9));
  });

  test('still reports the best single accuracy', () {
    final average = GpsRunningAverage()
      ..add(fix(45, accuracy: 12))
      ..add(fix(45, accuracy: 4));

    expect(average.accuracyMeters, 4);
  });
}
