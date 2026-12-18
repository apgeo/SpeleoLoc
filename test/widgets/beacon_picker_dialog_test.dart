import 'dart:async';

import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/ruuvi/ruuvi_scan_service.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/beacon_picker_dialog.dart';

import '../support/invented_ruuvi.dart';

/// The picker's Ruuvi half, fed by a stream the test controls instead of the
/// Bluetooth radio. The iBeacon plugin is answered by a stub channel.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await LocServ.inst.setLocale('en');
    await LocServ.inst.load();
  });

  const channel = MethodChannel('flutter_beacon');
  late AppDatabase db;
  late ProviderContainer container;
  late StreamController<RuuviSighting> sightings;

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => true);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: <Override>[appDatabaseProvider.overrideWithValue(db)],
    );
    initRootContainer(container);
    sightings = StreamController<RuuviSighting>.broadcast();
  });

  tearDown(() async {
    await sightings.close();
    container.dispose();
    await db.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BeaconPickerDialog(ruuviSightings: sightings.stream),
        ),
      ),
    );
    // The dialog initialises the plugin and reads the stored UUIDs before it
    // subscribes.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }

  /// Takes the dialog down so its subscriptions are cancelled.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }

  testWidgets('lists a Ruuvi tag it hears', (tester) async {
    await open(tester);
    expect(
      find.text(LocServ.inst.t('beacon_picker_searching')),
      findsOneWidget,
    );

    sightings.add(inventedRuuviSighting());
    await tester.pump();
    await tester.pump();

    expect(find.textContaining(inventedRuuviMac), findsWidgets);
    expect(find.text(LocServ.inst.t('beacon_picker_searching')), findsNothing);
    await close(tester);
  });

  testWidgets('a failing scan shows the detection message instead of '
      'throwing', (tester) async {
    await open(tester);

    sightings.addError(StateError('adapter exploded 42'));
    await tester.pump();
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(
      find.text(LocServ.inst.t('beacon_detection_not_running')),
      findsOneWidget,
    );
    expect(find.textContaining('adapter exploded'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await close(tester);
  });
}
