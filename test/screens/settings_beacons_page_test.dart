import 'dart:io';

import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/beacon_tags_page.dart';
import 'package:speleoloc/screens/settings/beacon_lab_page.dart';
import 'package:speleoloc/screens/settings/settings_beacons_page.dart';
import 'package:speleoloc/services/beacon/beacon_detection_service.dart';
import 'package:speleoloc/services/beacon/beacon_match_engine.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';

import '../support/layout_harness.dart';
import '../support/pump_app.dart';

/// Settings → Beacon detection: the controls follow the master switch, what
/// they change is stored, and the tag and lab pages hang off it. Detection
/// itself is a service built for tests that never scans.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('settings_beacons_page_test');
    mockPathProvider(documents: root);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        beaconDetectionServiceProvider.overrideWith(
          (ref) => BeaconDetectionService.forTesting(
            featureEnabled: false,
            loadConfig: BeaconDetectionConfig.load,
          ),
        ),
      ],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    root.deleteSync(recursive: true);
  });

  Future<T> run<T>(WidgetTester tester, Future<T> Function() body) async =>
      (await tester.runAsync(body)) as T;

  Future<void> open(WidgetTester tester, BeaconDetectionConfig config) async {
    // Tall enough that every row is built without scrolling.
    tester.view.physicalSize = const Size(800, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await run(tester, config.save);
    await pumpScreen(tester, container, const SettingsBeaconsPage());
  }

  Future<BeaconDetectionConfig> stored(WidgetTester tester) =>
      run(tester, BeaconDetectionConfig.load);

  SwitchListTile switchTile(WidgetTester tester, String titleKey) =>
      tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, LocServ.inst.t(titleKey)),
      );

  List<Slider> sliders(WidgetTester tester) =>
      tester.widgetList<Slider>(find.byType(Slider)).toList();

  testWidgets('with detection off only the master switch can be changed', (
    tester,
  ) async {
    await open(tester, const BeaconDetectionConfig());

    expect(switchTile(tester, 'beacon_detection_enable').value, isFalse);
    expect(switchTile(tester, 'beacon_detection_enable').onChanged, isNotNull);
    for (final key in const [
      'beacon_detection_auto_open',
      'beacon_detection_sound',
      'beacon_background_enable',
    ]) {
      expect(switchTile(tester, key).onChanged, isNull, reason: key);
    }
    expect(sliders(tester), hasLength(3));
    for (final slider in sliders(tester)) {
      expect(slider.onChanged, isNull);
    }
  });

  testWidgets('shows the stored threshold, cooldown and scan interval', (
    tester,
  ) async {
    await open(
      tester,
      const BeaconDetectionConfig(
        enabled: true,
        rssiThresholdDbm: -82,
        cooldownSec: 600,
        backgroundEnabled: true,
        backgroundScanIntervalSec: 20,
      ),
    );

    expect(
      find.text(
        LocServ.inst.t('beacon_detection_threshold_desc', {'v': '-82'}),
      ),
      findsOneWidget,
    );
    expect(
      find.text(LocServ.inst.t('beacon_detection_cooldown_desc', {'v': '10'})),
      findsOneWidget,
    );
    expect(
      find.text(LocServ.inst.t('beacon_background_interval_desc', {'v': '20'})),
      findsOneWidget,
    );
    expect(switchTile(tester, 'beacon_detection_enable').value, isTrue);
    expect(switchTile(tester, 'beacon_background_enable').value, isTrue);
    for (final slider in sliders(tester)) {
      expect(slider.onChanged, isNotNull);
    }
  });

  testWidgets('the scan interval can only be moved while background '
      'detection is on', (tester) async {
    await open(tester, const BeaconDetectionConfig(enabled: true));

    final all = sliders(tester);
    expect(all[0].onChanged, isNotNull);
    expect(all[1].onChanged, isNotNull);
    expect(all[2].onChanged, isNull);
  });

  testWidgets('moving the threshold slider stores the new threshold', (
    tester,
  ) async {
    await open(tester, const BeaconDetectionConfig(enabled: true));

    await tester.drag(find.byType(Slider).first, const Offset(-200, 0));
    await settleWithRealTime(tester);

    final config = await stored(tester);
    expect(config.rssiThresholdDbm, lessThan(-75));
    expect(
      find.text(
        LocServ.inst.t('beacon_detection_threshold_desc', {
          'v': '${config.rssiThresholdDbm}',
        }),
      ),
      findsOneWidget,
    );
  });

  testWidgets('the toggles store their choice', (tester) async {
    await open(tester, const BeaconDetectionConfig(enabled: true));

    await tester.tap(
      find.widgetWithText(
        SwitchListTile,
        LocServ.inst.t('beacon_detection_auto_open'),
      ),
    );
    await settleWithRealTime(tester);
    await tester.tap(
      find.widgetWithText(
        SwitchListTile,
        LocServ.inst.t('beacon_detection_sound'),
      ),
    );
    await settleWithRealTime(tester);

    final config = await stored(tester);
    expect(config.autoOpenPlace, isTrue);
    expect(config.soundEnabled, isFalse);
    expect(switchTile(tester, 'beacon_detection_auto_open').value, isTrue);
    expect(switchTile(tester, 'beacon_detection_sound').value, isFalse);
  });

  testWidgets('switching detection off stores it and locks the controls', (
    tester,
  ) async {
    await open(tester, const BeaconDetectionConfig(enabled: true));

    await tester.tap(
      find.widgetWithText(
        SwitchListTile,
        LocServ.inst.t('beacon_detection_enable'),
      ),
    );
    await settleWithRealTime(tester, rounds: 12);

    expect((await stored(tester)).enabled, isFalse);
    expect(switchTile(tester, 'beacon_detection_enable').value, isFalse);
    expect(switchTile(tester, 'beacon_detection_sound').onChanged, isNull);
    expect(sliders(tester).first.onChanged, isNull);
  });

  testWidgets('the tag management row opens the tag list', (tester) async {
    await open(tester, const BeaconDetectionConfig());

    await tester.tap(find.text(LocServ.inst.t('tag_management_title')));
    await settleWithRealTime(tester);

    expect(find.byType(BeaconTagsPage), findsOneWidget);
  });

  testWidgets('the lab row opens the beacon lab', (tester) async {
    await open(tester, const BeaconDetectionConfig());

    await tester.tap(find.text(LocServ.inst.t('beacon_lab')));
    await settleWithRealTime(tester);

    expect(find.byType(BeaconLabPage), findsOneWidget);
  });
}
