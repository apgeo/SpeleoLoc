import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_map/cave_map_page.dart';
import 'package:speleoloc/services/location/location_service.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

import '../../support/fake_location_service.dart';
import '../../support/layout_harness.dart';
import '../../support/pump_app.dart';

/// A capture stopped while location readiness is still being asked for
/// ends quietly on the map, whatever an earlier capture left behind.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late Directory root;
  late _GatedLocation location;

  setUp(() {
    root = Directory.systemTemp.createTempSync('cave_map_gps_capture_test');
    mockPathProvider(documents: root);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => root.path,
        );
    db = AppDatabase.forTesting(NativeDatabase.memory());
    location = _GatedLocation();
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        locationServiceProvider.overrideWithValue(location),
      ],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await location.close();
    await db.close();
    root.deleteSync(recursive: true);
  });

  testWidgets('a capture withdrawn after an earlier one shows no toast', (
    tester,
  ) async {
    await tester.runAsync(() => setAutoToursDisabled(true));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: (context, child) => Stack(
            children: [
              SizedBox.expand(child: child),
              const AppToastHost(),
            ],
          ),
          home: const CaveMapPage(),
        ),
      ),
    );
    await settleWithRealTime(tester, rounds: 5);
    final loc = LocServ.inst;

    await tester.tap(find.byTooltip(loc.t('map_add_point')));
    await settleWithRealTime(tester, rounds: 8);
    await tester.tap(find.text(loc.t('map_new_cave')));
    await settleWithRealTime(tester, rounds: 8);

    // An earlier capture that got a fix and was stopped.
    await tester.tap(find.text(loc.t('map_use_my_location')));
    await settleWithRealTime(tester, rounds: 2);
    location.latest.add(fakeFix(lat: 45.5, lng: 22.5));
    await settleWithRealTime(tester, rounds: 2);
    await tester.tap(find.text(loc.t('map_gps_average_stop')));
    await settleWithRealTime(tester, rounds: 2);

    // The next one waits on the permission prompt, and a tap on the map
    // places the point by hand meanwhile.
    final gate = location.readyGate = Completer<LocationReadiness>();
    await tester.tap(find.text(loc.t('map_use_my_location')));
    await settleWithRealTime(tester, rounds: 2);
    await tester.tap(find.byType(FlutterMap), warnIfMissed: false);
    // Past the map's double-tap window, after which the tap lands.
    await settleWithRealTime(tester, rounds: 8);
    gate.complete(LocationReadiness.ready);
    await settleWithRealTime(tester, rounds: 3);

    expect(location.streamRequests, 1);
    expect(find.text(loc.t('gps_error_title')), findsNothing);
    expect(find.text(loc.t('gps_service_disabled_short')), findsNothing);
    expect(find.text(loc.t('gps_permission_denied_short')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await settleWithRealTime(tester, rounds: 3);
  });
}

class _GatedLocation extends FakeLocationService {
  /// When set, readiness waits on it: the permission prompt is open.
  Completer<LocationReadiness>? readyGate;

  @override
  Future<LocationReadiness> ensureReady() =>
      readyGate?.future ?? super.ensureReady();
}
