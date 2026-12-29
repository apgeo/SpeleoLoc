import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/protected_caves/location_protection_repository.dart';

/// What the caver answered, per SilexGIS installation, to sending it caves
/// that another installation protects.
///
/// Asked once and gone by from then on. Kept under the installation rather
/// than under the profile, so a profile pointed at another one asks anew, and
/// this device's own: another caver's yes must not send them from here.
class SilexgisProtectedCavesConsent {
  SilexgisProtectedCavesConsent(AppDatabase db)
    : _configs = ConfigurationRepository(db),
      _marks = LocationProtectionRepository(db);

  final IConfigurationRepository _configs;
  final LocationProtectionRepository _marks;

  /// Whether they may be sent to the installation of [profileUuid]; null
  /// while the caver has not said.
  Future<bool?> answerFor(String profileUuid) async {
    final answer = (await _read())[await _marks.serverKeyOf(profileUuid)];
    return answer is bool ? answer : null;
  }

  Future<void> remember(String profileUuid, {required bool send}) async =>
      _configs.writeJson(ConfigKey.silexgisProtectedCavesConsent, {
        ...await _read(),
        await _marks.serverKeyOf(profileUuid): send,
      });

  Future<Map<String, dynamic>> _read() =>
      _configs.readJson(ConfigKey.silexgisProtectedCavesConsent);
}
