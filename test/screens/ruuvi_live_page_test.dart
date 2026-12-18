import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/screens/ruuvi_live_page.dart';
import 'package:speleoloc/services/ruuvi/ruuvi_scan_service.dart';

import '../support/invented_ruuvi.dart';
import '../support/layout_harness.dart';

/// The live readout of one tag, fed by a stream the test controls instead of
/// the Bluetooth radio.
void main() {
  useLayoutHarness();

  late StreamController<RuuviSighting> sightings;

  setUp(() => sightings = StreamController<RuuviSighting>.broadcast());
  tearDown(() => sightings.close());

  Future<void> open(
    WidgetTester tester, {
    String mac = inventedRuuviMac,
  }) async {
    // Tall enough for the whole readout, which is a lazily built list.
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: RuuviLivePage(macAddress: mac, sightings: sightings.stream),
      ),
    );
  }

  Future<void> hear(WidgetTester tester, RuuviSighting s) async {
    sightings.add(s);
    await tester.pump();
    await tester.pump();
  }

  /// Takes the page down, which also stops its once-a-second timer.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
  }

  const waiting = 'Waiting for tag advertisements';

  testWidgets('waits for the tag and has no values yet', (tester) async {
    await open(tester);
    expect(find.textContaining(waiting), findsOneWidget);
    expect(find.text('Temperature'), findsNothing);
    await close(tester);
  });

  testWidgets('shows the values of the tag it was opened for', (tester) async {
    await open(tester);
    await hear(tester, inventedRuuviSighting());
    expect(find.text('8.25 °C'), findsOneWidget);
    expect(find.text('93.5 %'), findsOneWidget);
    expect(find.text('912.4 hPa'), findsOneWidget);
    expect(find.text('2900 mV'), findsOneWidget);
    expect(find.textContaining('RSSI: -71 dBm'), findsOneWidget);
    expect(find.textContaining('TX power: 4 dBm'), findsOneWidget);
    expect(find.textContaining('(4, -8, 1012) mG'), findsOneWidget);
    expect(find.byIcon(Icons.battery_alert), findsNothing);
    await close(tester);
  });

  testWidgets('matches the address whatever its letter case', (tester) async {
    await open(tester, mac: inventedRuuviMac.toLowerCase());
    await hear(tester, inventedRuuviSighting());
    expect(find.text('8.25 °C'), findsOneWidget);
    await close(tester);
  });

  testWidgets('ignores advertisements of other tags', (tester) async {
    await open(tester);
    await hear(
      tester,
      inventedRuuviSighting(mac: 'AA:BB:CC:99:99:99', temperatureC: 30),
    );
    expect(find.text('30.00 °C'), findsNothing);
    expect(find.textContaining(waiting), findsOneWidget);
    await close(tester);
  });

  testWidgets('values the tag does not report show as dashes', (tester) async {
    await open(tester);
    await hear(
      tester,
      inventedRuuviSighting(
        humidityPct: null,
        pressureHpa: null,
        batteryMv: null,
        txPowerDbm: null,
        movementCounter: null,
      ),
    );
    expect(find.text('—'), findsNWidgets(3));
    expect(find.textContaining('TX power'), findsNothing);
    expect(find.textContaining('Movement count: —'), findsOneWidget);
    await close(tester);
  });

  testWidgets('warns about a low battery', (tester) async {
    await open(tester);
    await hear(tester, inventedRuuviSighting(batteryMv: 2300));
    expect(find.byIcon(Icons.battery_alert), findsOneWidget);
    await close(tester);
  });

  testWidgets('estimates packet loss from gaps in the sequence', (
    tester,
  ) async {
    await open(tester);
    await hear(tester, inventedRuuviSighting(sequence: 10));
    expect(find.textContaining('Packet loss'), findsNothing);
    await hear(tester, inventedRuuviSighting(sequence: 11));
    await hear(tester, inventedRuuviSighting(sequence: 13));
    // 3 packets received where 4 were due.
    expect(find.textContaining('Packet loss: 25 % (3/4)'), findsOneWidget);
    // A copy of the frame just received is not a new packet.
    await hear(tester, inventedRuuviSighting(sequence: 13));
    expect(find.textContaining('Packet loss: 25 % (3/4)'), findsOneWidget);
    await close(tester);
  });

  testWidgets('the sequence counter wrapping around is no loss', (
    tester,
  ) async {
    await open(tester);
    await hear(tester, inventedRuuviSighting(sequence: 65533));
    await hear(tester, inventedRuuviSighting(sequence: 65534));
    await hear(tester, inventedRuuviSighting(sequence: 0));
    expect(find.textContaining('Packet loss: 0 % (3/3)'), findsOneWidget);
    await close(tester);
  });

  testWidgets('the age line keeps counting while nothing arrives', (
    tester,
  ) async {
    await open(tester);
    await hear(
      tester,
      inventedRuuviSighting(
        seenAt: DateTime.now().subtract(const Duration(seconds: 7)),
      ),
    );
    expect(find.textContaining('Updated 7s ago'), findsOneWidget);
    // The age is read off the wall clock, which the test clock does not move.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1100)),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('Updated 8s ago'), findsOneWidget);
    await close(tester);
  });

  testWidgets('leaving stops listening and stops the timer', (tester) async {
    await open(tester);
    await hear(tester, inventedRuuviSighting());
    expect(sightings.hasListener, isTrue);
    await close(tester);
    expect(sightings.hasListener, isFalse);
    // A late advertisement and a later tick must find nothing to update.
    sightings.add(inventedRuuviSighting());
    await tester.pump(const Duration(seconds: 3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a failing scan is told to the user, not thrown', (tester) async {
    await open(tester);
    sightings.addError(StateError('adapter exploded 42'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('check Bluetooth is on'), findsOneWidget);
    expect(find.textContaining('adapter exploded'), findsNothing);
    await close(tester);
  });

  testWidgets('a failure after values keeps them and says so', (tester) async {
    await open(tester);
    await hear(tester, inventedRuuviSighting());
    sightings.addError(StateError('adapter exploded 42'));
    await tester.pump();
    await tester.pump();
    expect(find.text('8.25 °C'), findsOneWidget);
    expect(find.textContaining('check Bluetooth is on'), findsOneWidget);
    // Advertisements arriving again withdraw the warning.
    await hear(tester, inventedRuuviSighting(sequence: 101));
    expect(find.textContaining('check Bluetooth is on'), findsNothing);
    await close(tester);
  });
}
