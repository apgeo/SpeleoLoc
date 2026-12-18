import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/screens/gps_recorder_page.dart';
import 'package:speleoloc/services/location/location_service.dart';

import '../support/fake_location_service.dart';
import '../support/layout_harness.dart';

/// The recorder around a faked device location: what it shows while fixes
/// arrive, what Capture freezes, and that leaving lets go of the GPS.
void main() {
  useLayoutHarness();

  late FakeLocationService location;

  setUp(() => location = FakeLocationService());
  tearDown(() => location.close());

  /// Opens the page as a route, so a result handed back by "Use this" can be
  /// read, and lets the session's start-up run.
  Future<Future<GpsRecorderResult?>> open(WidgetTester tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const Scaffold(body: Text('caller'));
          },
        ),
      ),
    );
    final result = Navigator.push<GpsRecorderResult>(
      context,
      MaterialPageRoute(
        builder: (_) => GpsRecorderPage(locationService: location),
      ),
    );
    // The waiting indicator spins for ever, so settle on frames, not idleness.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    return result;
  }

  Future<void> fix(
    WidgetTester tester,
    double lat,
    double lng, {
    double accuracy = 8,
    bool altitudeKnown = true,
    double altitude = 100,
  }) async {
    location.latest.add(
      fakeFix(
        lat: lat,
        lng: lng,
        accuracy: accuracy,
        altitude: altitude,
        altitudeKnown: altitudeKnown,
      ),
    );
    await tester.pump();
  }

  /// The value shown next to [label] in the live card.
  String valueOf(WidgetTester tester, String label) {
    final row = find
        .ancestor(of: find.text(label).first, matching: find.byType(Row))
        .first;
    final texts = tester
        .widgetList<Text>(find.descendant(of: row, matching: find.byType(Text)))
        .map((t) => t.data)
        .toList();
    return texts[1]!;
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.tap(find.byType(BackButton));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  bool enabled(WidgetTester tester, String label) {
    final button = find.ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
    );
    return tester.widget<ButtonStyleButton>(button.first).onPressed != null;
  }

  testWidgets('waits for a fix with Capture and Use this unavailable', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('Waiting for GPS fix…'), findsOneWidget);
    expect(enabled(tester, 'Capture'), isFalse);
    expect(enabled(tester, 'Use this'), isFalse);
  });

  testWidgets('shows the best accuracy and the sample count', (tester) async {
    await open(tester);
    await fix(tester, 45.0, 25.0, accuracy: 10);
    await fix(tester, 45.0002, 25.0002, accuracy: 4);
    expect(valueOf(tester, 'Samples'), '2');
    expect(valueOf(tester, 'Accuracy'), '±4.0 m');
    expect(find.text('Waiting for GPS fix…'), findsNothing);
    expect(enabled(tester, 'Capture'), isTrue);
  });

  testWidgets('altitude averages only the fixes that report one', (
    tester,
  ) async {
    await open(tester);
    await fix(tester, 45, 25, altitude: 100);
    await fix(tester, 45, 25, altitudeKnown: false);
    await fix(tester, 45, 25, altitude: 110);
    expect(valueOf(tester, 'Samples'), '3');
    // 100 m and 110 m; the fix without altitude adds no 0 m to the mean.
    expect(valueOf(tester, 'Altitude'), '105.0 m');
  });

  testWidgets('shows a dash while no fix has reported an altitude', (
    tester,
  ) async {
    await open(tester);
    await fix(tester, 45, 25, altitudeKnown: false);
    expect(valueOf(tester, 'Altitude'), '—');
  });

  testWidgets('Capture freezes the mean while the live values move on', (
    tester,
  ) async {
    await open(tester);
    await fix(tester, 45.0, 25.0, accuracy: 5);
    await tester.tap(find.text('Capture'));
    await tester.pump();
    await fix(tester, 45.1, 25.1, accuracy: 5);
    expect(find.text('45.0000000'), findsOneWidget);
    expect(find.text('45.0500000'), findsOneWidget);
  });

  testWidgets('Use this returns the captured snapshot', (tester) async {
    final result = await open(tester);
    await fix(tester, 45.0, 25.0, accuracy: 6);
    await fix(tester, 45.0, 25.0, accuracy: 3, altitudeKnown: false);
    await tester.tap(find.text('Capture'));
    await tester.pump();
    await tester.tap(find.text('Use this'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final r = (await result)!;
    expect(r.latitude, closeTo(45.0, 1e-9));
    expect(r.longitude, closeTo(25.0, 1e-9));
    expect(r.samples, 2);
    expect(r.accuracyMeters, 3);
    expect(r.altitude, 100);
  });

  testWidgets('Discard withdraws the snapshot and Use this with it', (
    tester,
  ) async {
    await open(tester);
    await fix(tester, 45, 25);
    await tester.tap(find.text('Capture'));
    await tester.pump();
    expect(enabled(tester, 'Use this'), isTrue);
    await tester.tap(find.byTooltip('Discard captured snapshot'));
    await tester.pump();
    expect(enabled(tester, 'Use this'), isFalse);
  });

  testWidgets('leaving without Use this returns nothing and lets go of GPS', (
    tester,
  ) async {
    final result = await open(tester);
    await fix(tester, 45, 25);
    expect(location.anyListener, isTrue);
    await leave(tester);
    expect(await result, isNull);
    expect(location.anyListener, isFalse);
  });

  testWidgets('a fix arriving after the page was left is not an error', (
    tester,
  ) async {
    await open(tester);
    final stream = location.latest;
    await leave(tester);
    stream.add(fakeFix(lat: 45, lng: 25));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('switched-off location services offer the settings and restart', (
    tester,
  ) async {
    location.readiness = LocationReadiness.serviceDisabled;
    await open(tester);
    expect(find.text('Location services disabled'), findsOneWidget);
    expect(location.streamRequests, 0);

    location.onOpenLocationSettings = () =>
        location.readiness = LocationReadiness.ready;
    await tester.tap(find.text('Open Settings'));
    await tester.pump();
    await tester.pump();
    expect(location.openLocationSettingsCalls, 1);
    expect(location.streamRequests, 1);
    expect(find.text('Waiting for GPS fix…'), findsOneWidget);
  });

  testWidgets('a denied permission offers the app settings', (tester) async {
    location.readiness = LocationReadiness.permissionDeniedForever;
    await open(tester);
    expect(find.text('Location permission denied'), findsOneWidget);
    await tester.tap(find.text('Open Settings'));
    await tester.pump();
    expect(location.openAppSettingsCalls, 1);
  });

  group('a failing position stream', () {
    testWidgets('is reported without the exception text', (tester) async {
      await open(tester);
      location.latest.addError(StateError('secret internal detail 42'));
      await tester.pump();
      expect(find.text('GPS error'), findsOneWidget);
      expect(find.textContaining('secret internal detail'), findsNothing);
    });

    testWidgets('Retry starts a new position stream', (tester) async {
      await open(tester);
      location.latest.addError(StateError('lost'));
      await tester.pump();
      await tester.tap(find.text('Retry'));
      // Cancelling the old subscription completes on the real event loop.
      for (var i = 0; i < 20 && location.streamRequests < 2; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(location.streamRequests, 2);
      expect(find.text('GPS error'), findsNothing);
      await fix(tester, 45, 25);
      expect(valueOf(tester, 'Samples'), '1');
    });
  });
}
