import 'package:speleoloc/services/sync/ftp/ftp_host_key_store.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile_repository.dart';
import 'package:speleoloc/services/sync/ftp/sftp_host_key.dart';
import 'package:speleoloc/utils/app_logger.dart';

/// A sync endpoint baked into the binary at build time.
///
/// Field/demo builds (a caving-congress APK, a club hand-out) ship with the
/// shared account already filled in so nobody has to type a host and password
/// on a phone in a cave. Values arrive via `--dart-define-from-file=<settings>`
/// under the `ftp_seed_*` keys; an empty `ftp_seed_host` — the default, and
/// what store builds use — means the build ships no endpoint at all.
class FtpSeedConfig {
  final String displayName;
  final FtpProtocol protocol;
  final String host;

  /// `null` uses the protocol's default port.
  final int? port;

  final String username;

  /// Written to the OS keystore when the profile is created. Anyone with the
  /// APK can recover it, so only ever seed accounts whose credentials are
  /// meant to be shared.
  final String password;

  final String remoteFolder;

  /// The SFTP server's `SHA256:<base64>` host-key fingerprint, as
  /// `ssh-keygen -lf` prints it. Pinned when the profile is created, so even
  /// the first connection checks the server instead of trusting whichever
  /// one answers. Empty pins nothing.
  final String hostKey;

  const FtpSeedConfig({
    required this.displayName,
    required this.protocol,
    required this.host,
    required this.port,
    required this.username,
    required this.password,
    required this.remoteFolder,
    this.hostKey = '',
  });

  /// The values compiled into this build.
  static FtpSeedConfig fromEnvironment() => FtpSeedConfig(
    displayName: const String.fromEnvironment('ftp_seed_name'),
    protocol: _parseProtocol(
      const String.fromEnvironment('ftp_seed_protocol', defaultValue: 'ftp'),
    ),
    host: const String.fromEnvironment('ftp_seed_host'),
    // 0 (the int.fromEnvironment default) means "protocol default port".
    port: const int.fromEnvironment('ftp_seed_port') == 0
        ? null
        : const int.fromEnvironment('ftp_seed_port'),
    username: const String.fromEnvironment('ftp_seed_username'),
    password: const String.fromEnvironment('ftp_seed_password'),
    remoteFolder: const String.fromEnvironment(
      'ftp_seed_remote_folder',
      defaultValue: '/',
    ),
    hostKey: const String.fromEnvironment('ftp_seed_host_key'),
  );

  bool get isConfigured => host.trim().isNotEmpty;

  static FtpProtocol _parseProtocol(String name) => FtpProtocol.values
      .firstWhere((p) => p.name == name, orElse: () => FtpProtocol.ftp);
}

/// Creates the build's seeded profile when the database has none yet, and
/// makes it the active (default) endpoint when no other profile is.
///
/// Runs on every start because a replace-import (test-archive load, restore
/// from backup) can swap in a database without it. Never overwrites an
/// existing profile: whatever the user edited afterwards — password
/// included — wins. Never puts back a profile the caver deleted, and never
/// takes the default from a profile the caver chose: a sync uploads the
/// whole database to the default endpoint, and this one is a shared account.
Future<void> ensureSeededFtpProfile(
  FtpProfileRepository repository, {
  FtpSeedConfig? config,
  FtpHostKeyStore? hostKeys,
}) async {
  final seed = config ?? FtpSeedConfig.fromEnvironment();
  if (!seed.isConfigured) return;
  // An FTPS profile would only sit there refusing to connect, since the FTP
  // library cannot check the server's certificate. Seeding nothing leaves
  // the build's maker an obvious gap rather than a profile that fails later.
  if (seed.protocol == FtpProtocol.ftps) {
    AppLogger.of('FtpProfileSeed').warning(
      'Not seeding "${seed.displayName}" (${seed.host}): ftp_seed_protocol '
      'is ftps, which is no longer supported; use sftp',
    );
    return;
  }

  final existing = await repository.list();
  if (existing.any((p) => p.profileUuid == seededFtpProfileUuid)) return;
  if (await repository.isSeededProfileDismissed()) return;

  final profile = FtpProfile(
    profileUuid: seededFtpProfileUuid,
    displayName: seed.displayName.isEmpty ? seed.host : seed.displayName,
    protocol: seed.protocol,
    host: seed.host,
    port: seed.port,
    username: seed.username,
    remoteFolder: seed.remoteFolder.isEmpty ? '/' : seed.remoteFolder,
  );
  // Before the profile exists: a failure then leaves nothing seeded, and the
  // next start tries again, instead of a profile whose first connection
  // trusts blindly.
  await _pinHostKey(profile, seed.hostKey, hostKeys ?? FtpHostKeyStore());

  final hadDefault = await repository.getDefaultProfile() != null;
  await repository.save(profile, password: seed.password);
  if (!hadDefault) await repository.setDefaultUuid(seededFtpProfileUuid);
  AppLogger.of(
    'FtpProfileSeed',
  ).info('Seeded built-in FTP profile "${seed.displayName}" (${seed.host})');
}

/// Records [hostKey] as the key [profile] trusts. A value that is not a
/// fingerprint pins nothing and the profile is seeded anyway, trusting on
/// first use as an unpinned one does; the log says so, for whoever made the
/// build.
Future<void> _pinHostKey(
  FtpProfile profile,
  String hostKey,
  FtpHostKeyStore hostKeys,
) async {
  if (hostKey.trim().isEmpty) return;
  final log = AppLogger.of('FtpProfileSeed');
  if (profile.protocol != FtpProtocol.sftp) {
    log.warning(
      'ftp_seed_host_key ignored: only an sftp profile checks a host key',
    );
    return;
  }
  final fingerprint = SftpHostKey.parseFingerprint(hostKey);
  if (fingerprint == null) {
    log.warning(
      'ftp_seed_host_key is not a SHA256:<base64> fingerprint; pinning '
      'nothing, so the first connection trusts whichever key it is shown',
    );
    return;
  }
  await hostKeys.write(
    profile.profileUuid,
    SftpHostKey(
      host: profile.host,
      port: profile.effectivePort,
      keyType: '',
      fingerprint: fingerprint,
      recordedAt: DateTime.now(),
    ),
  );
}
