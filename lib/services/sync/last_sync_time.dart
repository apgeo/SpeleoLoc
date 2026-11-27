import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_state_repository.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile_numbers.dart';

/// When this device last exchanged data with the others: the later of the
/// last finished FTP sync and the last page read from a club server.
class LastSyncTime {
  LastSyncTime(this._configs, this._silexgis);

  final IConfigurationRepository _configs;
  final SilexgisLocalStateRepository _silexgis;

  Future<DateTime?> latest() async {
    final times = [await _ftp(), await _silexgis.latestSetSyncAt()].nonNulls;
    if (times.isEmpty) return null;
    return times.reduce((a, b) => a.isAfter(b) ? a : b);
  }

  Future<DateTime?> _ftp() async {
    final finished = int.tryParse(
      await _configs.readString(ConfigKey.ftpLastSyncedAt) ?? '',
    );
    final ms = finished ?? await _latestUpload();
    return ms == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  }

  /// A device that synced before finish times were kept has only its upload
  /// times; the newest stands in until its next sync finishes.
  Future<int?> _latestUpload() async {
    final times = FtpProfileNumbers.decode(
      await _configs.readString(ConfigKey.ftpLastUploadAt),
    ).values;
    return times.isEmpty ? null : times.reduce((a, b) => a > b ? a : b);
  }
}
