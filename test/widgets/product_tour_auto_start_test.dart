import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/field_status_providers.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/widgets/field_tour_gate.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/tour_auto_start_scope.dart';

/// Help tours start by themselves the first time a screen opens — but
/// never underground: not during a trip, not with detection on, and never
/// on the screens a caver first meets in the cave.
void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late ValueNotifier<bool> detection;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    detection = ValueNotifier(false);
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        beaconDetectionEnabledProvider.overrideWithValue(detection),
      ],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    detection.dispose();
    await db.close();
  });

  /// Opens a screen with tour [tourId] under [wrap] and returns how often
  /// its tour started by itself.
  Future<int> autoStarts(
    WidgetTester tester,
    String tourId, {
    Widget Function(Widget screen)? wrap,
  }) async {
    final started = <String>[];
    final screen = _TourScreen(
      key: ValueKey(tourId),
      tourId: tourId,
      onStart: started.add,
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: wrap == null ? screen : wrap(screen)),
      ),
    );
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    return started.length;
  }

  testWidgets('a surface screen starts its tour on the first visit', (
    tester,
  ) async {
    expect(await autoStarts(tester, 'home'), 1);
  });

  testWidgets('the in-cave screens never start a tour by themselves', (
    tester,
  ) async {
    for (final id in [
      'scanner',
      'map_viewer',
      'cave_trip',
      'cave_trip_list',
      'geofeature_documents',
      'camera_capture',
      'sound_recorder',
      'cave_place',
    ]) {
      expect(inCaveTourIds, contains(id));
    }
    expect(await autoStarts(tester, 'scanner'), 0);
    expect(await autoStarts(tester, 'cave_place'), 0);
  });

  testWidgets('no tour starts while the scope says the caver is in the '
      'field', (tester) async {
    expect(
      await autoStarts(
        tester,
        'home',
        wrap: (s) => TourAutoStartScope(inTheField: true, child: s),
      ),
      0,
    );
  });

  testWidgets('an open trip holds the tours back', (tester) async {
    await tester.runAsync(() async {
      final cave = await container.read(caveRepositoryProvider).addCave('C');
      await container.read(caveTripServiceProvider).startTrip(cave, 'Trip');
    });
    expect(
      await autoStarts(tester, 'home', wrap: (s) => FieldTourGate(child: s)),
      0,
    );
  });

  testWidgets('detection switched on holds the tours back', (tester) async {
    detection.value = true;
    expect(
      await autoStarts(tester, 'home', wrap: (s) => FieldTourGate(child: s)),
      0,
    );
  });

  testWidgets('above ground with nothing running, the gate lets the tour '
      'start', (tester) async {
    expect(
      await autoStarts(tester, 'home', wrap: (s) => FieldTourGate(child: s)),
      1,
    );
  });

  testWidgets('the Automatic help tours switch off stops every tour', (
    tester,
  ) async {
    await tester.runAsync(() => setAutoToursDisabled(true));
    expect(await autoStarts(tester, 'home'), 0);
  });
}

class _TourScreen extends StatefulWidget {
  const _TourScreen({super.key, required this.tourId, required this.onStart});

  final String tourId;
  final ValueChanged<String> onStart;

  @override
  State<_TourScreen> createState() => _TourScreenState();
}

class _TourScreenState extends State<_TourScreen>
    with ProductTourMixin<_TourScreen> {
  @override
  String get tourId => widget.tourId;
  @override
  final TourKeySet tourKeys = TourKeySet(['body']);
  @override
  List<TourStepDef> get tourSteps => const [];

  @override
  void startScreenTour() => widget.onStart(tourId);

  @override
  Widget build(BuildContext context) =>
      Scaffold(body: SizedBox.expand(key: tourKeys['body']));
}
