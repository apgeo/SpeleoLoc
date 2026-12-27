import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/providers/trip_readiness_providers.dart';
import 'package:speleoloc/services/trip_readiness/trip_readiness.dart';
import 'package:speleoloc/services/trip_readiness/trip_readiness_service.dart';
import 'package:speleoloc/utils/clock.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/start_trip/start_trip_dialog.dart';

import '../support/layout_harness.dart';

/// Stands in for the service so each fact can be set by hand, and counts
/// how often the card asked, to see it read again after a fix.
class _FakeReadiness implements TripReadinessService {
  _FakeReadiness(this.current);

  TripReadiness current;
  bool failing = false;
  int reads = 0;
  int cameraRequests = 0;
  int detectionTurnOns = 0;

  @override
  Future<TripReadiness> read() async {
    reads++;
    if (failing) throw StateError('database closed');
    return current;
  }

  @override
  Future<void> allowCamera() async {
    cameraRequests++;
    current = _with(current, camera: CameraReadiness.granted);
  }

  @override
  Future<void> turnOnDetection() async {
    detectionTurnOns++;
    current = _with(current, detection: DetectionReadiness.running);
  }
}

final _now = DateTime(2026, 11, 5, 9, 30);

const _allMissing = TripReadiness(
  username: null,
  camera: CameraReadiness.askable,
  detection: DetectionReadiness.off,
  hasReportTemplate: false,
  lastSync: null,
  ftpConfigured: false,
);

final _allReady = TripReadiness(
  username: 'ana',
  camera: CameraReadiness.granted,
  detection: DetectionReadiness.running,
  hasReportTemplate: true,
  lastSync: (at: DateTime(2026, 11, 5, 8, 14), receivedOnly: false),
  ftpConfigured: true,
);

TripReadiness _with(
  TripReadiness r, {
  CameraReadiness? camera,
  DetectionReadiness? detection,
  DateTime? syncedAt,
  bool receivedOnly = false,
}) => TripReadiness(
  username: r.username,
  camera: camera ?? r.camera,
  detection: detection ?? r.detection,
  hasReportTemplate: r.hasReportTemplate,
  lastSync: syncedAt == null
      ? r.lastSync
      : (at: syncedAt, receivedOnly: receivedOnly),
  ftpConfigured: r.ftpConfigured,
);

Widget _scope(_FakeReadiness fake, Widget child) => ProviderScope(
  overrides: [
    tripReadinessServiceProvider.overrideWithValue(fake),
    clockProvider.overrideWithValue(FakeClock(_now)),
  ],
  child: child,
);

void main() {
  useLayoutHarness();

  testLaysOutEverywhere(
    'the start-trip dialog with every line asking for attention',
    () => _scope(
      _FakeReadiness(_allMissing),
      const StartTripDialog(
        caveTitle: 'Example Cave with a long name',
        suggestedTitle: 'Example Cave with a long name 2026/11/05',
      ),
    ),
  );

  /// Opens the dialog over a button; the answer is added to the returned
  /// list once the dialog closes.
  Future<List<String?>> open(WidgetTester tester, _FakeReadiness fake) async {
    final answers = <String?>[];
    await tester.pumpWidget(
      _scope(
        fake,
        MaterialApp(
          onGenerateRoute: (settings) => MaterialPageRoute<void>(
            settings: settings,
            builder: (_) => Scaffold(
              appBar: AppBar(),
              body: Text('route ${settings.name}'),
            ),
          ),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => answers.add(
                await showStartTripDialog(
                  context,
                  caveTitle: 'Example Cave',
                  suggestedTitle: 'Example Cave 2026/11/05',
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return answers;
  }

  String t(String key, [Map<String, String>? args]) =>
      LocServ.inst.t(key, args);

  testWidgets('names the cave, and says when everything is ready', (
    tester,
  ) async {
    await open(tester, _FakeReadiness(_allReady));

    expect(find.text('Start trip in Example Cave'), findsOneWidget);
    expect(find.text('Recording as: ana'), findsOneWidget);
    expect(find.text(t('trip_ready_camera_ok')), findsOneWidget);
    expect(find.text(t('trip_ready_detection_running')), findsOneWidget);
    expect(find.text(t('trip_ready_template_ok')), findsOneWidget);
    expect(find.text('Last sync: today 08:14'), findsOneWidget);
    expect(find.byIcon(Icons.error), findsNothing);
  });

  testWidgets('a camera that is not allowed shows its own line, with the fix', (
    tester,
  ) async {
    final fake = _FakeReadiness(_allMissing);
    await open(tester, fake);

    expect(find.text(t('trip_ready_camera_missing')), findsOneWidget);
    final readsBefore = fake.reads;
    await tester.tap(find.text(t('trip_ready_allow_now')));
    await tester.pumpAndSettle();

    expect(fake.cameraRequests, 1);
    expect(fake.reads, greaterThan(readsBefore));
    expect(find.text(t('trip_ready_camera_ok')), findsOneWidget);
    expect(find.text(t('trip_ready_allow_now')), findsNothing);
  });

  testWidgets('a camera refused for good offers the system settings', (
    tester,
  ) async {
    await open(
      tester,
      _FakeReadiness(_with(_allMissing, camera: CameraReadiness.blocked)),
    );

    expect(find.text(t('open_settings')), findsOneWidget);
    expect(find.text(t('trip_ready_allow_now')), findsNothing);
  });

  testWidgets('every missing item is named, and Start still starts', (
    tester,
  ) async {
    final answers = await open(tester, _FakeReadiness(_allMissing));

    expect(find.text(t('trip_ready_user_none')), findsOneWidget);
    expect(find.text(t('trip_ready_detection_off')), findsOneWidget);
    expect(find.text(t('trip_ready_template_none')), findsOneWidget);
    expect(find.text(t('trip_ready_sync_never')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('start_trip_start')));
    await tester.pumpAndSettle();

    expect(answers, ['Example Cave 2026/11/05']);
  });

  testWidgets('a card that cannot be read steps aside, and Start still '
      'starts', (tester) async {
    final answers = await open(
      tester,
      _FakeReadiness(_allReady)..failing = true,
    );

    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.byKey(const ValueKey('trip_ready_user')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('start_trip_start')));
    await tester.pumpAndSettle();
    expect(answers, ['Example Cave 2026/11/05']);
  });

  testWidgets('Start uses the typed title; an emptied one falls back to the '
      'suggestion; Cancel starts nothing', (tester) async {
    final answers = await open(tester, _FakeReadiness(_allReady));
    await tester.enterText(
      find.byKey(const ValueKey('start_trip_title')),
      '  Upper series  ',
    );
    await tester.tap(find.byKey(const ValueKey('start_trip_start')));
    await tester.pumpAndSettle();
    expect(answers, ['Upper series']);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('start_trip_title')), '');
    await tester.tap(find.byKey(const ValueKey('start_trip_start')));
    await tester.pumpAndSettle();
    expect(answers.last, 'Example Cave 2026/11/05');

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('start_trip_cancel')));
    await tester.pumpAndSettle();
    expect(answers.last, isNull);
  });

  testWidgets('detection that is off is switched on from the card', (
    tester,
  ) async {
    final fake = _FakeReadiness(_allMissing);
    await open(tester, fake);

    await tester.tap(find.text(t('trip_ready_turn_on')));
    await tester.pumpAndSettle();

    expect(fake.detectionTurnOns, 1);
    expect(find.text(t('trip_ready_detection_running')), findsOneWidget);
  });

  testWidgets('a build without beacons shows no detection line', (
    tester,
  ) async {
    await open(
      tester,
      _FakeReadiness(
        _with(_allReady, detection: DetectionReadiness.unavailable),
      ),
    );

    expect(find.byKey(const ValueKey('trip_ready_detection')), findsNothing);
    expect(find.byKey(const ValueKey('trip_ready_sync')), findsOneWidget);
  });

  testWidgets('Add opens the report templates, and the card reads again on '
      'the way back', (tester) async {
    final fake = _FakeReadiness(_allMissing);
    await open(tester, fake);
    final readsBefore = fake.reads;

    await tester.tap(find.text(t('add')));
    await tester.pumpAndSettle();
    expect(find.text('route $tripReportTemplatesRoute'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(fake.reads, greaterThan(readsBefore));
    expect(find.byKey(const ValueKey('start_trip_start')), findsOneWidget);
  });

  testWidgets('a sync of the day before reads as yesterday', (tester) async {
    await open(
      tester,
      _FakeReadiness(_with(_allReady, syncedAt: DateTime(2026, 11, 4, 18, 2))),
    );
    expect(find.text('Last sync: yesterday 18:02'), findsOneWidget);
    expect(find.byIcon(Icons.error), findsNothing);
  });

  testWidgets('a sync that only received is not shown as a sync', (
    tester,
  ) async {
    await open(
      tester,
      _FakeReadiness(
        _with(
          _allReady,
          syncedAt: DateTime(2026, 11, 5, 8, 14),
          receivedOnly: true,
        ),
      ),
    );
    expect(
      find.text('Last received: today 08:14. Changes made here were not sent.'),
      findsOneWidget,
    );
    expect(find.textContaining('Last sync'), findsNothing);
    expect(find.byIcon(Icons.error), findsOneWidget);
  });

  testWidgets('a sync older than a week asks for attention', (tester) async {
    await open(
      tester,
      _FakeReadiness(_with(_allReady, syncedAt: DateTime(2026, 10, 20, 7))),
    );
    expect(find.text('Last sync: 2026/10/20 07:00'), findsOneWidget);
    expect(find.byIcon(Icons.error), findsOneWidget);
  });

  testWidgets('every line with a fix, and both answers, are 48 dp tall', (
    tester,
  ) async {
    await open(tester, _FakeReadiness(_allMissing));

    for (final key in [
      'trip_ready_user',
      'trip_ready_camera',
      'trip_ready_detection',
      'trip_ready_template',
      'trip_ready_sync',
      'start_trip_start',
      'start_trip_cancel',
    ]) {
      expect(
        tester.getSize(find.byKey(ValueKey(key))).height,
        greaterThanOrEqualTo(48),
        reason: key,
      );
    }
  });
}
