import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:speleoloc/services/location/location_service.dart';

/// A last known fix stands in for the current one only while it is recent:
/// one from yesterday would put the caver where they no longer are.
void main() {
  final now = DateTime(2026, 11, 17, 12);

  Position fixAt(DateTime timestamp) => Position(
    latitude: 45,
    longitude: 22,
    timestamp: timestamp,
    accuracy: 10,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 0,
    headingAccuracy: 0,
    speed: 0,
    speedAccuracy: 0,
  );

  test('keeps a last known fix from a minute ago', () {
    final fix = fixAt(now.subtract(const Duration(minutes: 1)));
    expect(recentLastKnown(fix, now), same(fix));
  });

  test('drops a last known fix older than the limit', () {
    final fix = fixAt(
      now.subtract(lastKnownFixMaxAge + const Duration(seconds: 1)),
    );
    expect(recentLastKnown(fix, now), isNull);
  });

  test('keeps a fix stamped slightly ahead of the clock', () {
    final fix = fixAt(now.add(const Duration(seconds: 5)));
    expect(recentLastKnown(fix, now), same(fix));
  });

  test('no fix stays no fix', () {
    expect(recentLastKnown(null, now), isNull);
  });
}
