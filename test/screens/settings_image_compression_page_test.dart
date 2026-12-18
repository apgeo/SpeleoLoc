import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/settings_image_compression_page.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/image_compression_settings.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/load_error_view.dart';

import '../support/pump_app.dart';

/// The page edits the stored image-compression choice: it shows what was
/// stored, every change is stored as it is made, and a read that fails says
/// so instead of leaving a spinner.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await LocServ.inst.setLocale('en');
    await LocServ.inst.load();
  });

  late AppDatabase db;
  late _FlakyReads configs;
  late ProviderContainer container;

  String t(String key) => LocServ.inst.t(key);

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    configs = _FlakyReads(db);
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        configurationRepositoryProvider.overrideWithValue(configs),
      ],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> open(WidgetTester tester) =>
      pumpScreen(tester, container, const SettingsImageCompressionPage());

  Future<ImageCompressionSettings> stored(WidgetTester tester) async =>
      (await tester.runAsync(ImageCompressionSettings.load))!;

  Future<void> store(WidgetTester tester, ImageCompressionSettings s) async {
    await tester.runAsync(s.save);
  }

  Finder field(String key) => find.widgetWithText(TextField, t(key));

  testWidgets('with nothing stored, compression is off with the medium '
      'preset', (tester) async {
    await open(tester);

    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isFalse,
    );
    expect(
      tester
          .widget<DropdownButton<ImageCompressionProfile>>(
            find.byType(DropdownButton<ImageCompressionProfile>),
          )
          .value,
      ImageCompressionProfile.medium,
    );
    // Off: the profile and the numbers cannot be edited.
    expect(
      tester.widget<TextField>(field('image_max_resolution')).enabled,
      isFalse,
    );
  });

  testWidgets('shows the stored choice, with the preset spelled out', (
    tester,
  ) async {
    await tester.runAsync(
      () => const ImageCompressionSettings(
        enabled: true,
        profile: ImageCompressionProfile.high,
        maxResolution: 1280,
        quality: 65,
      ).save(),
    );
    await open(tester);

    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isTrue,
    );
    expect(find.text(t('image_compression_profile_high')), findsOneWidget);
    expect(find.textContaining('1280px'), findsOneWidget);
    expect(find.textContaining('65%'), findsOneWidget);
    // A preset fixes the numbers.
    expect(
      tester.widget<TextField>(field('image_max_resolution')).enabled,
      isFalse,
    );
  });

  testWidgets('turning compression on is stored', (tester) async {
    await open(tester);

    await tester.tap(find.byType(SwitchListTile));
    await settleWithRealTime(tester, rounds: 2);

    expect((await stored(tester)).enabled, isTrue);
  });

  testWidgets('picking a profile stores its preset and shows the numbers', (
    tester,
  ) async {
    await store(tester, const ImageCompressionSettings(enabled: true));
    await open(tester);

    await tester.tap(find.byType(DropdownButton<ImageCompressionProfile>));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t('image_compression_profile_very_high')).last);
    await settleWithRealTime(tester, rounds: 2);

    final after = await stored(tester);
    expect(after.profile, ImageCompressionProfile.veryHigh);
    expect(after.maxResolution, 800);
    expect(after.quality, 45);
    expect(find.textContaining('800px'), findsOneWidget);
  });

  testWidgets('in manual mode a typed number is stored, an invalid one is '
      'not', (tester) async {
    await store(
      tester,
      const ImageCompressionSettings(
        enabled: true,
        profile: ImageCompressionProfile.manual,
      ),
    );
    await open(tester);

    await tester.enterText(field('image_max_resolution'), '1000');
    await tester.enterText(field('image_quality'), '70');
    await settleWithRealTime(tester, rounds: 2);
    var after = await stored(tester);
    expect(after.maxResolution, 1000);
    expect(after.quality, 70);

    await tester.enterText(field('image_quality'), '101');
    await tester.enterText(field('image_max_resolution'), '0');
    await settleWithRealTime(tester, rounds: 2);
    after = await stored(tester);
    expect(after.maxResolution, 1000);
    expect(after.quality, 70);
  });

  testWidgets('a read that fails offers a retry instead of a spinner', (
    tester,
  ) async {
    await store(
      tester,
      const ImageCompressionSettings(
        enabled: true,
        profile: ImageCompressionProfile.low,
        maxResolution: 3840,
        quality: 92,
      ),
    );
    configs.failing = true;
    await open(tester);

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(LoadErrorView), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNothing);

    configs.failing = false;
    await tester.tap(find.text(t('retry')));
    await settleWithRealTime(tester, rounds: 3);

    expect(find.byType(LoadErrorView), findsNothing);
    expect(find.textContaining('3840px'), findsOneWidget);
  });
}

/// Reads of the compression settings can be made to fail.
class _FlakyReads extends ConfigurationRepository {
  _FlakyReads(super.db);

  bool failing = false;

  @override
  Future<Map<String, dynamic>> readJson(
    String key, {
    Map<String, dynamic> Function()? defaults,
  }) {
    if (failing) throw StateError('invented: unreadable');
    return super.readJson(key, defaults: defaults);
  }
}
