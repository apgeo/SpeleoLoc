import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/protected_caves/location_protection_repository.dart';

/// Whether the protection marks on this phone are all there, so that a cave
/// without one may pass for not protected.
///
/// They are not from the update that brought the marks until each
/// installation this phone has caves from was read to the end: the caves were
/// downloaded without them, and a read cut short leaves the rest unmarked. One
/// finished read settles an installation for good, since from then on every
/// row brings its mark along.
///
/// Kept with the data and not carried over when the database is replaced: it
/// is about the caves in this very database.
class ProtectionMarksCoverage {
  ProtectionMarksCoverage(this._db)
    : _configs = ConfigurationRepository(_db),
      _marks = LocationProtectionRepository(_db);

  final AppDatabase _db;
  final IConfigurationRepository _configs;
  final LocationProtectionRepository _marks;

  /// With [besides], whatever is missing from the installation of that key
  /// does not count.
  Future<bool> isComplete({String? besides}) async =>
      (await _missing(await _read())).every((server) => server == besides);

  /// Records that the features of [profileUuid] were read to the end. Every
  /// stored position came with its rows' marks, the update having dropped the
  /// older ones, so a read that ends has covered them all.
  Future<void> readToEnd(String profileUuid) async {
    final known = await _read();
    final server = await _marks.serverKeyOf(profileUuid);
    if (known[server] != true) await _write({...known, server: true});
  }

  /// Keeps in mind that marks are missing when [profileUuid] is about to be
  /// forgotten: its caves stay on the phone, and what tells that they came
  /// from there does not. Call it while the profile is still listed with the
  /// address they came from.
  Future<void> beforeForgetting(String profileUuid) async {
    final known = await _read();
    final server = await _marks.serverKeyOf(profileUuid);
    if (known[server] == null &&
        (await _profilesWithCaves()).contains(profileUuid)) {
      await _write({...known, server: false});
    }
  }

  /// The caver's word that the missing marks will not come any more, such as
  /// from a server that is gone: what is known counts as all there is. It
  /// says nothing of the installation of the key [besides].
  Future<void> takeAsComplete({String? besides}) async {
    final known = await _read();
    await _write({
      ...known,
      for (final server in await _missing(known))
        if (server != besides) server: true,
    });
  }

  /// The installations whose marks are missing.
  Future<Set<String>> _missing(Map<String, dynamic> known) async => {
    for (final MapEntry(:key, :value) in known.entries)
      if (value != true) key,
    for (final profile in await _profilesWithCaves())
      if (await _marks.serverKeyOf(profile) case final server
          when known[server] != true)
        server,
  };

  /// The profiles this phone has exchanged caves, areas or places with. A
  /// revision is kept for each such row, from its first download or upload.
  Future<List<String>> _profilesWithCaves() async => [
    for (final row
        in await _db
            .customSelect(
              'SELECT DISTINCT profile_uuid FROM silexgis_row_revision '
              "WHERE entity_table IN ('surface_areas', 'caves', "
              "'cave_areas', 'cave_places')",
            )
            .get())
      row.read<String>('profile_uuid'),
  ];

  Future<Map<String, dynamic>> _read() =>
      _configs.readJson(ConfigKey.protectionMarksRead);

  Future<void> _write(Map<String, dynamic> known) =>
      _configs.writeJson(ConfigKey.protectionMarksRead, known);
}
