import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/cave_trip_service.dart';
import 'package:speleoloc/services/location/last_located_place.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/app_routes.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/qr_code_lookup_handler.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

import 'pump_app.dart';

/// Scans end to end on an in-memory database, with the camera faked: an
/// invented cave whose places carry label codes, and stand-in pages for
/// the routes a scan opens, each able to start the next scan.
///
/// Call [setUpChannels] once in `setUpAll`, and [open] / [close] around
/// each test.
class ScanFlowHarness {
  late AppDatabase db;
  late ProviderContainer container;
  late CaveTripService trips;
  late Uuid cave;

  /// Place ids by label code: `c1` and `c2` are pinned chambers, `en` the
  /// entrance.
  late Map<String, Uuid> places;

  /// Extra buttons for the home page, by label.
  final Map<String, Future<void> Function(BuildContext)> homeActions = {};

  static Future<void> setUpChannels() async {
    await LocServ.inst.setLocale('en');
    await LocServ.inst.load();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.steenbakker.mobile_scanner/scanner/method'),
      (call) async => null,
    );
    // Camera granted (PermissionStatus index 1).
    messenger.setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/permissions/methods'),
      (call) async => switch (call.method) {
        'checkPermissionStatus' => 1,
        'requestPermissions' => {for (final p in call.arguments as List) p: 1},
        _ => null,
      },
    );
    for (final name in ['event', 'deviceOrientation']) {
      messenger.setMockStreamHandler(
        EventChannel('dev.steenbakker.mobile_scanner/scanner/$name'),
        MockStreamHandler.inline(onListen: (_, _) {}),
      );
    }
  }

  void open() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        lastLocatedPlaceProvider.overrideWithValue(LastLocatedPlace()),
      ],
    );
    initRootContainer(container);
  }

  Future<void> close() async {
    container.dispose();
    await db.close();
  }

  QrCodeLookupHandler get handler =>
      container.read(qrCodeLookupHandlerProvider);

  Future<void> seed(WidgetTester tester) async {
    await tester.runAsync(() async {
      await setAutoToursDisabled(true);
      trips = container.read(caveTripServiceProvider);
      await container.read(currentUserServiceProvider).currentOrSystem();
      cave = await container.read(caveRepositoryProvider).addCave('Test Cave');
      final map = Uuid.v7();
      await db
          .into(db.rasterMaps)
          .insert(
            RasterMapsCompanion.insert(
              uuid: map,
              title: 'Plan',
              mapType: 'plane view',
              fileName: 'plan.png',
              caveUuid: cave,
            ),
          );
      places = {};
      for (final (code, title, entrance) in [
        ('c1', 'Chamber 1', 0),
        ('c2', 'Chamber 2', 0),
        ('en', 'Entrance', 1),
      ]) {
        final uuid = Uuid.v7();
        places[code] = uuid;
        await db
            .into(db.cavePlaces)
            .insert(
              CavePlacesCompanion.insert(
                uuid: uuid,
                title: title,
                caveUuid: cave,
                qrCodeResourceIdentifier: Value(code),
                isEntrance: Value(entrance),
              ),
            );
        await db
            .into(db.cavePlaceToRasterMapDefinitions)
            .insert(
              CavePlaceToRasterMapDefinitionsCompanion.insert(
                uuid: Uuid.v7(),
                cavePlaceUuid: uuid,
                rasterMapUuid: map,
                xCoordinate: const Value(10),
                yCoordinate: const Value(10),
              ),
            );
      }
    });
  }

  Route<dynamic>? _routes(RouteSettings settings) {
    switch (settings.name) {
      case cavePlaceViewRoute:
        final args = settings.arguments! as CavePlaceViewRouteArgs;
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => ScanFlowPage(
            label: 'viewer ${args.cavePlaceUuid}',
            actions: _scanActions(),
          ),
        );
      case cavePlaceRoute:
        final args = settings.arguments! as CavePlaceRouteArgs;
        return MaterialPageRoute<bool>(
          settings: settings,
          builder: (_) => ScanFlowPage(label: 'place ${args.cavePlaceUuid}'),
        );
    }
    return null;
  }

  Map<String, Future<void> Function(BuildContext)> _scanActions() => {
    'scan': (c) => handler.openAndHandle(c),
    for (final code in ['c1', 'c2'])
      'lookup $code': (c) => handler.handleScannedCode(c, code),
  };

  Future<void> host(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          onGenerateRoute: _routes,
          builder: (context, child) => Stack(
            children: [
              SizedBox.expand(child: child),
              const AppToastHost(),
            ],
          ),
          home: ScanFlowPage(
            label: 'home',
            actions: {..._scanActions(), ...homeActions},
          ),
        ),
      ),
    );
    await settle(tester);
  }

  /// Database work runs on real time; route transitions on test time.
  static Future<void> settle(WidgetTester tester) async {
    await settleWithRealTime(tester);
    await tester.pump(const Duration(milliseconds: 400));
    await settleWithRealTime(tester, rounds: 2);
  }

  static Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder.last);
    await settle(tester);
  }

  /// Hands [code] to the open scanner as if the camera had read it.
  static Future<void> read(WidgetTester tester, String code) async {
    tester.widget<MobileScanner>(find.byType(MobileScanner)).onDetect!(
      BarcodeCapture(barcodes: [Barcode(rawValue: code)]),
    );
    await settle(tester);
  }

  static void back(WidgetTester tester) =>
      tester.state<NavigatorState>(find.byType(Navigator)).pop();

  /// Leaves the toasts time to go, so no timer outlives the test.
  static Future<void> drain(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  }
}

class ScanFlowPage extends StatelessWidget {
  const ScanFlowPage({super.key, required this.label, this.actions = const {}});

  final String label;
  final Map<String, Future<void> Function(BuildContext)> actions;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: ListView(
        children: [
          Text(label),
          for (final MapEntry(:key, :value) in actions.entries)
            TextButton(onPressed: () => value(context), child: Text(key)),
        ],
      ),
    );
  }
}
