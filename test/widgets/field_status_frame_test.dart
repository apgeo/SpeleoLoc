import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/field_status_providers.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/cave_trip_service.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/clock.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/field_status/field_status_frame.dart';
import 'package:speleoloc/widgets/field_status/trip_status_strip.dart';

import '../support/layout_harness.dart';

/// The status strip above every screen: whether a trip is recording or
/// paused, for how long, with how many points, and whether detection is on —
/// and Pause/Resume one tap away.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late CaveTripService service;
  late ValueNotifier<bool> detection;
  late FakeClock clock;
  late Uuid caveUuid;
  late Uuid placeUuid;
  late List<Uuid> openedTrips;
  late int openedDetection;
  late int openedLogPoints;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    detection = ValueNotifier(false);
    clock = FakeClock(DateTime(2026, 11, 17, 9));
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        beaconDetectionEnabledProvider.overrideWithValue(detection),
        clockProvider.overrideWithValue(clock),
      ],
    );
    initRootContainer(container);
    service = container.read(caveTripServiceProvider);
    openedTrips = [];
    openedDetection = 0;
    openedLogPoints = 0;
  });

  tearDown(() async {
    container.dispose();
    detection.dispose();
    await db.close();
  });

  Future<T> run<T>(WidgetTester tester, Future<T> Function() body) async =>
      (await tester.runAsync(body)) as T;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<Uuid> startTrip(WidgetTester tester) => run(tester, () async {
    caveUuid = await container.read(caveRepositoryProvider).addCave('Cave');
    final places = container.read(cavePlaceRepositoryProvider);
    await places.addCavePlace(caveUuid, 'Chamber');
    placeUuid = (await places.findCavePlaceByTitle(caveUuid, 'Chamber'))!.uuid;
    return service.startTrip(caveUuid, 'Trip');
  });

  Future<void> pumpFrame(WidgetTester tester, {Widget? screen}) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(useMaterial3: true, fontFamily: 'Roboto'),
          builder: (context, child) => FieldStatusFrame(
            onOpenTrip: openedTrips.add,
            onOpenDetection: () => openedDetection++,
            onLogPoints: () => openedLogPoints++,
            child: child!,
          ),
          home:
              screen ??
              Scaffold(
                appBar: AppBar(title: const Text('Screen')),
                body: const SizedBox.expand(),
              ),
        ),
      ),
    );
    await settle(tester);
  }

  Finder stripText(String text) =>
      find.textContaining(text, findRichText: true);

  testWidgets('no trip and no detection: nothing above the screen', (
    tester,
  ) async {
    await pumpFrame(tester);

    expect(find.byType(TripStatusStrip), findsNothing);
    expect(stripText('Detection on'), findsNothing);
  });

  testWidgets('detection on with no trip shows the detection line, which '
      'opens the detection settings', (tester) async {
    detection.value = true;
    await pumpFrame(tester);

    expect(find.byType(TripStatusStrip), findsNothing);
    expect(stripText('Detection on'), findsOneWidget);

    await tester.tap(stripText('Detection on'));
    await tester.pump();
    expect(openedDetection, 1);
  });

  testWidgets('an open trip says Recording, its duration and its points, '
      'and tapping it opens that trip', (tester) async {
    final trip = await startTrip(tester);
    await pumpFrame(tester);

    expect(stripText('Recording'), findsOneWidget);
    expect(stripText('0 min'), findsOneWidget);
    expect(stripText('0 points'), findsOneWidget);

    await tester.tap(stripText('Recording'));
    await tester.pump();
    expect(openedTrips, [trip]);
  });

  testWidgets('the point count follows each recorded point, and the '
      'duration the clock', (tester) async {
    await startTrip(tester);
    await pumpFrame(tester);

    await run(tester, () => service.recordPoint(placeUuid));
    await settle(tester);
    expect(stripText('1 point'), findsOneWidget);

    clock.advance(const Duration(hours: 1, minutes: 12));
    await tester.pump(const Duration(seconds: 21));
    expect(stripText('1 h 12 min'), findsOneWidget);
  });

  testWidgets('Pause pauses the trip and the strip says Paused; Resume '
      'brings it back', (tester) async {
    await startTrip(tester);
    await pumpFrame(tester);
    final toggle = find.byKey(const ValueKey('trip_status_toggle_pause'));

    await tester.tap(toggle);
    await settle(tester);
    expect(service.isPausedNotifier.value, isTrue);
    expect(stripText('Paused'), findsOneWidget);
    expect(stripText('Recording'), findsNothing);
    expect(find.byIcon(Icons.pause_circle), findsOneWidget);

    await tester.tap(toggle);
    await settle(tester);
    expect(service.isPausedNotifier.value, isFalse);
    expect(stripText('Recording'), findsOneWidget);
  });

  testWidgets('Log points is one tap away on the strip, paused or not', (
    tester,
  ) async {
    await startTrip(tester);
    await pumpFrame(tester);
    final logPoints = find.byKey(const ValueKey('trip_status_log_points'));

    await tester.tap(logPoints);
    await tester.pump();
    expect(openedLogPoints, 1);
    expect(
      find.ancestor(
        of: logPoints,
        matching: find.byWidgetPredicate(
          (w) =>
              w is Semantics &&
              w.properties.label == LocServ.inst.t('log_points'),
        ),
      ),
      findsOneWidget,
      reason: 'the icon is named for a screen reader',
    );

    // Paused, the scanner says so on the first label and offers Resume.
    await tester.tap(find.byKey(const ValueKey('trip_status_toggle_pause')));
    await settle(tester);
    await tester.tap(logPoints);
    await tester.pump();
    expect(openedLogPoints, 2);
  });

  testWidgets('detection on during a trip shows on the trip strip', (
    tester,
  ) async {
    await startTrip(tester);
    detection.value = true;
    await pumpFrame(tester);

    expect(find.byIcon(Icons.bluetooth_searching), findsOneWidget);
    expect(stripText('Detection on'), findsNothing);
  });

  testWidgets('targets and text are sized for gloves and a headlamp', (
    tester,
  ) async {
    await startTrip(tester);
    await pumpFrame(tester);

    for (final key in ['trip_status_toggle_pause', 'trip_status_log_points']) {
      final button = tester.getSize(find.byKey(ValueKey(key)));
      expect(button.width, greaterThanOrEqualTo(48), reason: key);
      expect(button.height, greaterThanOrEqualTo(48), reason: key);
    }
    final text = tester.widget<RichText>(stripText('Recording'));
    expect(text.text.style!.fontSize, greaterThanOrEqualTo(14));
  });

  testWidgets('a strip appearing keeps the screen below, and takes the '
      'status bar inset from it', (tester) async {
    tester.view.padding = const FakeViewPadding(top: 72);
    addTearDown(tester.view.reset);
    final insets = <double>[];
    final screenKey = GlobalKey<_CounterState>();
    await pumpFrame(
      tester,
      screen: Builder(
        builder: (context) {
          insets.add(MediaQuery.paddingOf(context).top);
          return _Counter(key: screenKey);
        },
      ),
    );
    expect(insets.last, greaterThan(0));
    screenKey.currentState!.bump();
    final state = screenKey.currentState;

    await startTrip(tester);
    await settle(tester);

    expect(find.byType(TripStatusStrip), findsOneWidget);
    expect(screenKey.currentState, same(state));
    expect(screenKey.currentState!.count, 1);
    expect(insets.last, 0);

    await run(tester, () => service.stopTrip());
    await settle(tester);
    expect(find.byType(TripStatusStrip), findsNothing);
    expect(insets.last, greaterThan(0));
  });
}

class _Counter extends StatefulWidget {
  const _Counter({super.key});

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int count = 0;

  void bump() => setState(() => count++);

  @override
  Widget build(BuildContext context) => Text('count $count');
}
