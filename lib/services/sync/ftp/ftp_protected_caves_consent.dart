import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile.dart';

/// What the caver answered, per server, to sending protected caves there.
///
/// An FTP sync runs again and again, so it asks once and goes by the answer
/// from then on. The answer is about who can read that folder, so it is kept
/// under the server and folder rather than under the profile: a profile
/// pointed at another server asks anew. It is this device's own, and never
/// part of the profile, which another phone can take over.
class FtpProtectedCavesConsent {
  FtpProtectedCavesConsent(AppDatabase db)
    : _configs = ConfigurationRepository(db);

  final IConfigurationRepository _configs;

  /// Whether protected caves may be sent to [profile]'s server; null while
  /// the caver has not said.
  Future<bool?> answerFor(FtpProfile profile) async {
    final answers = await _configs.readJson(ConfigKey.ftpProtectedCavesConsent);
    final answer = answers[_serverOf(profile)];
    return answer is bool ? answer : null;
  }

  Future<void> remember(FtpProfile profile, {required bool send}) async {
    final answers = await _configs.readJson(ConfigKey.ftpProtectedCavesConsent);
    await _configs.writeJson(ConfigKey.ftpProtectedCavesConsent, {
      ...answers,
      _serverOf(profile): send,
    });
  }

  static String _serverOf(FtpProfile p) {
    final folder = p.remoteFolder.replaceAll(RegExp(r'^/+|/+$'), '');
    return '${p.protocol.name}://${p.username}@${p.host.toLowerCase()}'
        ':${p.effectivePort}/$folder';
  }
}
