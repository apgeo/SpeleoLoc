import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_state_repository.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile_numbers.dart';

/// When this device's data was last current, and whether its own changes
/// stayed behind then.
typedef LastSync = ({DateTime at, bool receivedOnly});

/// When this device last exchanged data with the others: the latest of the
/// last finished FTP sync, the last one that only received, and the last page
/// read from a club server.
class LastSyncTime {
  LastSyncTime(this._configs, this._silexgis);

  final IConfigurationRepository _configs;
  final SilexgisLocalStateRepository _silexgis;

  Future<LastSync?> latest() async {
    final synced = [await _ftp(), await _silexgis.latestSetSyncAt()].nonNulls;
    final received = _time(await _stored(ConfigKey.ftpLastReceivedAt));
    final times = <LastSync>[
      for (final at in synced) (at: at, receivedOnly: false),
      if (received != null) (at: received, receivedOnly: true),
    ];
    if (times.isEmpty) return null;
    return times.reduce((a, b) => a.at.isAfter(b.at) ? a : b);
  }

  Future<DateTime?> _ftp() async =>
      _time(await _stored(ConfigKey.ftpLastSyncedAt) ?? await _latestUpload());

  Future<int?> _stored(String key) async =>
      int.tryParse(await _configs.readString(key) ?? '');

  static DateTime? _time(int? ms) =>
      ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);

  /// A device that synced before finish times were kept has only its upload
  /// times; the newest stands in until its next sync finishes.
  Future<int?> _latestUpload() async {
    final times = FtpProfileNumbers.decode(
      await _configs.readString(ConfigKey.ftpLastUploadAt),
    ).values;
    return times.isEmpty ? null : times.reduce((a, b) => a > b ? a : b);
  }
}
