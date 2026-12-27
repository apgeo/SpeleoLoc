import 'dart:convert';

import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_secure_token_store.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile.dart';
import 'package:speleoloc/services/silexgis/silexgis_server_place_code_settings_repository.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/silexgis_place_code_settings_warning.dart';

/// The warning shows while this phone's place-code settings differ from the
/// club server's, and goes as soon as they agree.
void main() {
  const setId = 'set-1';
  const profile = SilexgisProfile(
    profileUuid: 'p-1',
    displayName: 'Clubul Speo Example',
    baseUrl: 'https://club.example.org',
    syncSetId: setId,
  );

  late AppDatabase db;
  late ProviderContainer container;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await LocServ.inst.setLocale('en');
    await LocServ.inst.load();
  });

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: <Override>[
        appDatabaseProvider.overrideWithValue(db),
        // The real one reaches for the platform keystore, which no test has.
        silexgisTokenStoreProvider.overrideWithValue(
          InMemoryRefreshTokenStore(),
        ),
      ],
    );
  });
  tearDown(() async {
    container.dispose();
    await db.close();
  });

  String separator(String value) => jsonEncode(<String, Object?>{
    'global_hierarchical': <String, Object?>{'segment_separator': value},
  });

  Future<void> setOwnSeparator(String value) => container
      .read(configurationRepositoryProvider)
      .writeString(
        ConfigKey.placeCodeStrategyConfig,
        separator(value),
        isSynced: true,
      );

  Future<void> pump(WidgetTester tester, {String? profileUuid}) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: SilexgisPlaceCodeSettingsWarning(profileUuid: profileUuid),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> serverKeepsSeparator(WidgetTester tester, String value) async {
    await tester.runAsync(() async {
      await container.read(silexgisProfileRepositoryProvider).save(profile);
      await SilexgisServerPlaceCodeSettingsRepository(
        container.read(configurationRepositoryProvider),
      ).record(profile.profileUuid, setId, <String, Object?>{
        ConfigKey.placeCodeStrategyConfig: separator(value),
      });
    });
  }

  /// The check reads the database, which answers outside the test's fake
  /// clock, so the frames are pumped while real time passes.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
  }

  final title = find.text(
    'This phone codes places differently from the club server',
  );

  testWidgets('takes no room when no server keeps settings', (tester) async {
    await pump(tester);

    expect(title, findsNothing);
  });

  testWidgets('names the setting that differs, and goes once the phone '
      'agrees', (tester) async {
    await tester.runAsync(() => setOwnSeparator('.'));
    await serverKeepsSeparator(tester, '-');

    await pump(tester);
    await settle(tester);

    expect(title, findsOneWidget);
    expect(
      find.textContaining('Clubul Speo Example keeps other place code'),
      findsOneWidget,
    );
    expect(
      find.text('• Segment separator: - on the server, . on this phone'),
      findsOneWidget,
    );

    await tester.runAsync(() => setOwnSeparator('-'));
    await settle(tester);

    expect(title, findsNothing);
  });

  testWidgets('limited to one server, another server\'s difference is not '
      'shown', (tester) async {
    await tester.runAsync(() => setOwnSeparator('.'));
    await serverKeepsSeparator(tester, '-');

    await pump(tester, profileUuid: 'p-other');
    await settle(tester);

    expect(title, findsNothing);
  });
}
