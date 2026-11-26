import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/place_code/cave_local_index_writer.dart';
import 'package:speleoloc/services/place_code/place_code_service.dart';
import 'package:speleoloc/services/place_code/place_code_settings_comparison.dart';
import 'package:speleoloc/services/place_code/place_code_settings_reader.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_secure_token_store.dart';
import 'package:speleoloc/services/silexgis/model/sync_download_page.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_place_code_settings_check.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_server_place_code_settings_repository.dart';

import 'contract_fixtures.dart';

/// The settings a sync set carries are compared with this phone's, and only
/// told about.
void main() {
  const setId = 'set-1';
  const profile = SilexgisProfile(
    profileUuid: 'p-1',
    displayName: 'Clubul Speo Example',
    baseUrl: 'https://club.example.org',
    syncSetId: setId,
  );

  late AppDatabase db;
  late ConfigurationRepository configs;
  late SilexgisProfileRepository profiles;
  late SilexgisServerPlaceCodeSettingsRepository serverSettings;
  late SilexgisPlaceCodeSettingsCheck check;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    configs = ConfigurationRepository(db);
    profiles = SilexgisProfileRepository(
      configs,
      InMemoryRefreshTokenStore(),
      SilexgisLocalStateRepository(db),
    );
    serverSettings = SilexgisServerPlaceCodeSettingsRepository(configs);
    check = SilexgisPlaceCodeSettingsCheck(
      profiles: profiles,
      serverSettings: serverSettings,
      own: PlaceCodeSettingsReader(
        configs,
        PlaceCodeService(db, caveIndexWriter: _NoIndexWrites()),
      ),
    );
    await profiles.save(profile);
  });
  tearDown(() => db.close());

  Map<String, Object?> separator(String value) => <String, Object?>{
    ConfigKey.placeCodeStrategy: 'global_hierarchical',
    ConfigKey.placeCodeStrategyConfig: jsonEncode(<String, Object?>{
      'global_hierarchical': <String, Object?>{'segment_separator': value},
    }),
  };

  Future<void> setOwn(Map<String, Object?> rows) async {
    for (final entry in rows.entries) {
      await configs.writeString(
        entry.key,
        entry.value! as String,
        isSynced: true,
      );
    }
  }

  test('the contract\'s first page holds no settings this app reads, so there '
      'is nothing to warn about', () async {
    final page = SyncDownloadPage.fromJson(
      ContractExchange('07-download-first-page').responseBody,
    );
    expect(page.settings, isNotEmpty);

    await serverSettings.record(profile.profileUuid, setId, page.settings);

    final stored = await serverSettings.read(profile.profileUuid);
    expect(stored!.setId, setId);
    expect(stored.rows, isEmpty);
    expect(await check.mismatches(), isEmpty);
  });

  test('only the place-code rows of the document are kept', () async {
    await serverSettings.record(profile.profileUuid, setId, <String, Object?>{
      ...separator('-'),
      'somethingElse': <String, Object?>{'a': 1},
    });

    final stored = await serverSettings.read(profile.profileUuid);
    expect(stored!.rows.keys, unorderedEquals(separator('-').keys));
  });

  test('a server that keeps another separator is named, with both '
      'values', () async {
    await setOwn(separator('.'));
    await serverSettings.record(profile.profileUuid, setId, separator('-'));

    final found = await check.mismatches();

    expect(found, hasLength(1));
    expect(found.single.serverName, 'Clubul Speo Example');
    expect(found.single.differences, <PlaceCodeSettingDifference>[
      const PlaceCodeSettingDifference(
        PlaceCodeSettingKind.strategyRule,
        ruleKey: 'segment_separator',
        theirs: '-',
        own: '.',
      ),
    ]);
  });

  test('the warning goes once this phone has the same settings, and '
      'nothing of the server\'s is applied meanwhile', () async {
    await setOwn(separator('.'));
    await serverSettings.record(profile.profileUuid, setId, separator('-'));
    expect(await check.mismatches(), hasLength(1));
    expect(
      await configs.readString(ConfigKey.placeCodeStrategyConfig),
      separator('.')[ConfigKey.placeCodeStrategyConfig],
    );

    await setOwn(separator('-'));

    expect(await check.mismatches(), isEmpty);
  });

  test('settings read for a set the profile no longer carries are not '
      'compared', () async {
    await setOwn(separator('.'));
    await serverSettings.record(profile.profileUuid, setId, separator('-'));

    await profiles.save(profile.copyWith(syncSetId: 'set-2'));

    expect(await check.mismatches(), isEmpty);
  });

  test('a later read with no place-code settings clears the warning', () async {
    await setOwn(separator('.'));
    await serverSettings.record(profile.profileUuid, setId, separator('-'));

    await serverSettings.record(
      profile.profileUuid,
      setId,
      const <String, Object?>{},
    );

    expect(await check.mismatches(), isEmpty);
  });
}

class _NoIndexWrites implements CaveLocalIndexWriter {
  @override
  Future<void> setCaveLocalIndex(Uuid caveUuid, String caveLocalIndex) async {}
}
