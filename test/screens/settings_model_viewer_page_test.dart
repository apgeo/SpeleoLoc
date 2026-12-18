import 'dart:async';

import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/settings_model_viewer_page.dart';
import 'package:speleoloc/services/cave_model/model_viewer_engine.dart';
import 'package:speleoloc/services/cave_model/model_viewer_settings.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/load_error_view.dart';

/// The page edits what is stored: what it shows is what was stored, a switch
/// persists at once, and nothing is written from values that were never read.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await LocServ.inst.setLocale('en');
    await LocServ.inst.load();
  });

  late AppDatabase db;
  late _HeldReads configs;
  late ProviderContainer container;

  String t(String key) => LocServ.inst.t(key);

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    configs = _HeldReads(db);
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        configurationRepositoryProvider.overrideWithValue(configs),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> realTime(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  }

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SettingsModelViewerPage()),
      ),
    );
    await realTime(tester);
  }

  Future<void> store(ModelViewerSettings s) =>
      configs.writeJson(ModelViewerSettings.storageKey, s.toJson());

  Future<ModelViewerSettings> stored() async => ModelViewerSettings.fromJson(
    await configs.readJson(ModelViewerSettings.storageKey),
  );

  Finder switchTile(String key) => find.widgetWithText(SwitchListTile, t(key));

  bool isOn(WidgetTester tester, String key) =>
      tester.widget<SwitchListTile>(switchTile(key)).value;

  testWidgets('shows the stored values', (tester) async {
    await tester.runAsync(
      () => store(
        const ModelViewerSettings(
          stationMapping: true,
          markColourByArea: true,
          autoDownloadModels: false,
        ),
      ),
    );
    await open(tester);

    expect(isOn(tester, 'model_setting_mapping'), isTrue);
    expect(isOn(tester, 'model_setting_colour_by_area'), isTrue);
    expect(isOn(tester, 'model_setting_auto_download'), isFalse);
  });

  testWidgets('the viewer a model opens in is chosen here and stored at '
      'once', (tester) async {
    await tester.runAsync(
      () => store(const ModelViewerSettings(autoDownloadModels: false)),
    );
    await open(tester);

    Finder choice(String key) =>
        find.widgetWithText(RadioListTile<ModelViewerEngine>, t(key));
    await tester.scrollUntilVisible(choice('model_viewer_lochviewer'), 100);
    expect(
      tester
          .widget<RadioGroup<ModelViewerEngine>>(
            find.byType(RadioGroup<ModelViewerEngine>),
          )
          .groupValue,
      ModelViewerEngine.caveview,
    );
    expect(choice('model_viewer_caveview'), findsOneWidget);

    await tester.tap(choice('model_viewer_lochviewer'));
    await realTime(tester);
    final now = await tester.runAsync(stored);
    expect(now!.defaultEngine, ModelViewerEngine.lochviewer);
    expect(now.autoDownloadModels, isFalse);
  });

  testWidgets('colouring by area waits for station mapping', (tester) async {
    await tester.runAsync(
      () => store(const ModelViewerSettings(stationMapping: false)),
    );
    await open(tester);

    expect(
      tester
          .widget<SwitchListTile>(switchTile('model_setting_colour_by_area'))
          .onChanged,
      isNull,
    );
  });

  testWidgets('a switch is stored at once, leaving the others as they were', (
    tester,
  ) async {
    await tester.runAsync(
      () => store(
        const ModelViewerSettings(
          markColourByArea: true,
          autoDownloadModels: false,
        ),
      ),
    );
    await open(tester);

    await tester.tap(switchTile('model_setting_mapping'));
    await realTime(tester);

    expect(isOn(tester, 'model_setting_mapping'), isFalse);
    final after = (await tester.runAsync(stored))!;
    expect(after.stationMapping, isFalse);
    expect(after.markColourByArea, isTrue);
    expect(after.autoDownloadModels, isFalse);
  });

  testWidgets('no switch is offered before the stored values are read, so '
      'none can write the defaults over them', (tester) async {
    await tester.runAsync(
      () => store(
        const ModelViewerSettings(
          markColourByArea: true,
          autoDownloadModels: false,
        ),
      ),
    );
    final gate = configs.hold = Completer<void>();
    await open(tester);

    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    gate.complete();
    await realTime(tester);

    expect(isOn(tester, 'model_setting_colour_by_area'), isTrue);
    expect(isOn(tester, 'model_setting_auto_download'), isFalse);
    final after = (await tester.runAsync(stored))!;
    expect(after.markColourByArea, isTrue);
    expect(after.autoDownloadModels, isFalse);
  });

  testWidgets('values that cannot be read are not shown as if they were the '
      'settings, and a retry reads them again', (tester) async {
    await tester.runAsync(
      () => store(const ModelViewerSettings(autoDownloadModels: false)),
    );
    configs.failing = true;
    await open(tester);

    expect(find.byType(LoadErrorView), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNothing);

    configs.failing = false;
    await tester.tap(find.text(t('retry')));
    await realTime(tester);
    await realTime(tester);

    expect(find.byType(LoadErrorView), findsNothing);
    expect(isOn(tester, 'model_setting_auto_download'), isFalse);
  });
}

/// Reads of the model-viewer settings can be held back or made to fail.
class _HeldReads extends ConfigurationRepository {
  _HeldReads(super.db);

  Completer<void>? hold;
  bool failing = false;

  @override
  Future<Map<String, dynamic>> readJson(
    String key, {
    Map<String, dynamic> Function()? defaults,
  }) async {
    if (key == ModelViewerSettings.storageKey) {
      if (failing) throw StateError('invented: unreadable');
      await hold?.future;
    }
    return super.readJson(key, defaults: defaults);
  }
}
