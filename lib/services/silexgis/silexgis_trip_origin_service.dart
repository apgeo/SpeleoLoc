import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/silexgis/silexgis_people_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_trip_state_repository.dart';

/// The recordings on this device that came from an installation and that this
/// device did not make.
class SilexgisReceivedTrips {
  const SilexgisReceivedTrips({
    required this.installation,
    required this.recordings,
    this.recordedBy = const <Uuid, String>{},
  });

  /// The installation's name, as the caver configured it.
  final String installation;
  final Set<Uuid> recordings;

  /// The name of the caver who made a recording, for those the installation
  /// named one its people directory still lists.
  final Map<Uuid, String> recordedBy;

  bool contains(Uuid recording) => recordings.contains(recording);
}

/// Which of the trips list's recordings are another phone's, read from the
/// active installation — so the list can keep them out of the way — and who
/// the installation says recorded and scanned them.
///
/// Answers only with an active server profile: without one, every recording
/// on the device is shown as it always was.
class SilexgisTripOriginService {
  SilexgisTripOriginService({
    required SilexgisProfileRepository profiles,
    required SilexgisTripStateRepository trips,
    required SilexgisPeopleRepository people,
  }) : _profiles = profiles,
       _trips = trips,
       _people = people;

  final SilexgisProfileRepository _profiles;
  final SilexgisTripStateRepository _trips;
  final SilexgisPeopleRepository _people;

  /// Whether [recording] came from an installation as another phone's. Such a
  /// recording is stored with no device of its own, so its device cannot say
  /// whose it is.
  Future<bool> isReceived(Uuid recording) => _trips.wasReceived(recording);

  /// Null when there is no active installation, or nothing came from it.
  Future<SilexgisReceivedTrips?> received() async {
    final profile = await _profiles.getDefaultProfile();
    if (profile == null) return null;
    final recordings = await _trips.receivedRecordings(profile.profileUuid);
    if (recordings.isEmpty) return null;
    final names = await _names(profile.profileUuid);
    return SilexgisReceivedTrips(
      installation: profile.displayName,
      recordings: recordings.keys.toSet(),
      recordedBy: <Uuid, String>{
        for (final MapEntry(key: recording, value: caver) in recordings.entries)
          recording: ?names[caver],
      },
    );
  }

  /// The name of the caver who made each scan of [recording], for a recording
  /// received from the active installation, and only for scans whose caver is
  /// not the recording's own: naming the same caver on every scan would only
  /// repeat the trips list.
  Future<Map<Uuid, String>> scannedBy(Uuid recording) async {
    final profile = await _profiles.getDefaultProfile();
    if (profile == null) return const <Uuid, String>{};
    final authors = await _trips.authorsOf(profile.profileUuid, recording);
    if (!authors.received) return const <Uuid, String>{};
    final others = <Uuid, String>{
      for (final MapEntry(key: scan, value: caver) in authors.scannedBy.entries)
        if (caver != authors.recordedBy) scan: caver,
    };
    if (others.isEmpty) return const <Uuid, String>{};
    final names = await _names(profile.profileUuid);
    return <Uuid, String>{
      for (final MapEntry(key: scan, value: caver) in others.entries)
        scan: ?names[caver],
    };
  }

  // Named only through the directory as last read: a caver it no longer
  // lists, or a directory no longer offered, names nobody.
  Future<Map<String, String>> _names(String profileUuid) async =>
      <String, String>{
        for (final caver in await _people.readDirectory(profileUuid))
          caver.caverId: caver.fullName,
      };
}
