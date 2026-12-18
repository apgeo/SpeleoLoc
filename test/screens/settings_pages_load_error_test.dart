import 'dart:io';

import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/auto_tours_switch_tile.dart';
import 'package:speleoloc/screens/settings/debug_info_page.dart';
import 'package:speleoloc/screens/settings/settings_beacons_page.dart';
import 'package:speleoloc/screens/settings/settings_general_page.dart';
import 'package:speleoloc/screens/settings/settings_pdf_output_page.dart';
import 'package:speleoloc/screens/settings/settings_qr_generation_page.dart';
import 'package:speleoloc/screens/settings/settings_trip_log_page.dart';
import 'package:speleoloc/services/beacon/beacon_detection_service.dart';
import 'package:speleoloc/services/beacon/beacon_match_engine.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/load_error_view.dart';

import '../support/layout_harness.dart';
import '../support/pump_app.dart';

/// A settings page whose stored values cannot be read says so and offers a
/// retry, instead of showing defaults as if they were the stored choices or
/// spinning for ever. Controls that save a whole configuration are not
/// offered until it was read.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late Directory root;
  late _FlakyConfig config;

  setUp(() {
    root = Directory.systemTemp.createTempSync('settings_load_error_test');
    mockPathProvider(documents: root);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        configurationRepositoryProvider.overrideWith(
          (ref) => config = _FlakyConfig(ref.watch(appDatabaseProvider)),
        ),
        beaconDetectionServiceProvider.overrideWith(
          (ref) => BeaconDetectionService.forTesting(
            featureEnabled: false,
            loadConfig: BeaconDetectionConfig.load,
          ),
        ),
      ],
    );
    initRootContainer(container);
    // Built before the page is, so the test can arm it.
    container.read(configurationRepositoryProvider);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    root.deleteSync(recursive: true);
  });

  String t(String key) => LocServ.inst.t(key);

  Future<void> failsThenRecovers(
    WidgetTester tester,
    Widget page,
    String failingKey,
    Finder content,
  ) async {
    config.failing.add(failingKey);
    await pumpScreen(tester, container, page);

    expect(find.byType(LoadErrorView), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(content, findsNothing);

    config.failing.clear();
    await tester.tap(find.text(t('retry')));
    await settleWithRealTime(tester);

    expect(find.byType(LoadErrorView), findsNothing);
    expect(content, findsWidgets);
  }

  testWidgets('general settings', (tester) async {
    await failsThenRecovers(
      tester,
      const SettingsGeneralPage(),
      showHomeToolbarKey,
      find.text(t('app_language')),
    );
  });

  testWidgets('beacon detection settings', (tester) async {
    await failsThenRecovers(
      tester,
      const SettingsBeaconsPage(),
      beaconDetectionConfigKey,
      find.text(t('beacon_detection_enable')),
    );
  });

  testWidgets('trip log settings', (tester) async {
    await failsThenRecovers(
      tester,
      const SettingsTripLogPage(),
      'trip_log_regenerate_on_edit',
      find.text(t('trip_log_regenerate_on_edit')),
    );
  });

  testWidgets('QR generation settings offer no control until read', (
    tester,
  ) async {
    await failsThenRecovers(
      tester,
      const SettingsQrGenerationPage(),
      qrGenerationConfigKey,
      find.text(t('qr_output')),
    );
  });

  testWidgets('debug info', (tester) async {
    config.failAllRows = true;
    await pumpScreen(tester, container, const DebugInfoPage());
    expect(find.byType(LoadErrorView), findsOneWidget);

    config.failAllRows = false;
    await tester.tap(find.text(t('retry')));
    await settleWithRealTime(tester);

    expect(find.byType(LoadErrorView), findsNothing);
    expect(find.text(t('debug_info_data_dir')), findsOneWidget);
  });

  testWidgets('a screen opens when its tour cannot tell whether it was seen', (
    tester,
  ) async {
    config.failing.add('tour_auto_disabled');
    await pumpScreen(tester, container, const SettingsPdfOutputPage());

    expect(find.text(t('pdf_grid_layout')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the tours switch stays off while its choice is unread', (
    tester,
  ) async {
    config.failing.add('tour_auto_disabled');
    await pumpScreen(
      tester,
      container,
      const Scaffold(body: AutoToursSwitchTile()),
    );

    final tile = find.byType(SwitchListTile);
    expect(tester.widget<SwitchListTile>(tile).onChanged, isNull);
  });
}

class _FlakyConfig extends ConfigurationRepository {
  _FlakyConfig(super.db);

  /// Keys whose read throws.
  final Set<String> failing = {};
  bool failAllRows = false;

  @override
  Future<String?> readString(String key) async {
    if (failing.contains(key)) throw StateError('invented failure');
    return super.readString(key);
  }

  @override
  Future<List<Configuration>> getAllRows() async {
    if (failAllRows) throw StateError('invented failure');
    return super.getAllRows();
  }
}
