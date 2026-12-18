import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/ftp_sync_settings_page.dart';
import 'package:speleoloc/screens/settings/silexgis_decisions_page.dart';
import 'package:speleoloc/screens/settings/silexgis_sync_settings_page.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_secure_token_store.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile_repository.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile_repository.dart';
import 'package:speleoloc/widgets/load_error_view.dart';

/// The sync pages read their profiles once on opening. When that read throws
/// they say so and offer a retry, rather than spinning for ever — and the
/// server page must not mistake an unread profile for no server at all.
void main() {
  late AppDatabase db;
  late bool failing;
  late ProviderContainer container;

  setUp(() {
    failing = true;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: <Override>[
        appDatabaseProvider.overrideWithValue(db),
        // The real one reaches for the platform keystore, which no test has.
        silexgisTokenStoreProvider.overrideWithValue(
          InMemoryRefreshTokenStore(),
        ),
        silexgisProfileRepositoryProvider.overrideWith(
          (ref) => _FlakySilexgisProfiles(
            () => failing,
            ref.watch(configurationRepositoryProvider),
            ref.watch(silexgisTokenStoreProvider),
            ref.watch(silexgisLocalStateProvider),
          ),
        ),
        ftpProfileRepositoryProvider.overrideWith(
          (ref) =>
              _FlakyFtpProfiles(() => failing, ref.watch(appDatabaseProvider)),
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> failsThenRecovers(
    WidgetTester tester,
    Widget page,
    Finder content,
  ) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: page),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(LoadErrorView), findsOneWidget);
    expect(content, findsNothing);

    failing = false;
    await tester.tap(find.text('retry'));
    await tester.pumpAndSettle();

    expect(find.byType(LoadErrorView), findsNothing);
    expect(content, findsOneWidget);
  }

  testWidgets('SilexGIS decisions', (tester) async {
    await failsThenRecovers(
      tester,
      const SilexgisDecisionsPage(),
      find.text('silexgis_review_none'),
    );
  });

  testWidgets('SilexGIS server settings', (tester) async {
    await failsThenRecovers(
      tester,
      const SilexgisSyncSettingsPage(),
      find.text('silexgis_none_title'),
    );
  });

  testWidgets('FTP endpoints', (tester) async {
    await failsThenRecovers(
      tester,
      const FtpSyncSettingsPage(),
      find.text('ftp_no_profiles'),
    );
  });
}

class _FlakySilexgisProfiles extends SilexgisProfileRepository {
  _FlakySilexgisProfiles(
    this._failing,
    super.configs,
    super.tokens,
    super.localState,
  );

  final bool Function() _failing;

  @override
  Future<SilexgisProfile?> getDefaultProfile() async {
    if (_failing()) throw StateError('invented failure');
    return super.getDefaultProfile();
  }
}

class _FlakyFtpProfiles extends FtpProfileRepository {
  _FlakyFtpProfiles(this._failing, super.db);

  final bool Function() _failing;

  @override
  Future<List<FtpProfile>> list() async {
    if (_failing()) throw StateError('invented failure');
    return super.list();
  }
}
