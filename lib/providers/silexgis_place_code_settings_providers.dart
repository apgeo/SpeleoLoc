import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/place_code/place_code_settings_reader.dart';
import 'package:speleoloc/services/silexgis/silexgis_place_code_settings_check.dart';
import 'package:speleoloc/services/silexgis/silexgis_server_place_code_settings_repository.dart';

final silexgisPlaceCodeSettingsCheckProvider =
    Provider<SilexgisPlaceCodeSettingsCheck>(
      (ref) => SilexgisPlaceCodeSettingsCheck(
        profiles: ref.watch(silexgisProfileRepositoryProvider),
        serverSettings: SilexgisServerPlaceCodeSettingsRepository(
          ref.watch(configurationRepositoryProvider),
        ),
        own: PlaceCodeSettingsReader(
          ref.watch(configurationRepositoryProvider),
          ref.watch(placeCodeServiceProvider),
        ),
      ),
    );

/// The servers whose place-code settings differ from this device's, checked
/// again on every write to the configuration rows: both sides of the
/// comparison and the profiles all live there, so an edit on the place-code
/// page and a sync that read new settings both show at once.
final silexgisPlaceCodeMismatchesProvider =
    StreamProvider.autoDispose<List<SilexgisPlaceCodeMismatch>>((ref) async* {
      final db = ref.watch(appDatabaseProvider);
      final check = ref.watch(silexgisPlaceCodeSettingsCheckProvider);
      yield await check.mismatches();
      await for (final _ in db.tableUpdates(
        TableUpdateQuery.onTable(db.configurations),
      )) {
        yield await check.mismatches();
      }
    });
