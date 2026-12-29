import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/protected_caves/location_protection_repository.dart';
import 'package:speleoloc/services/protected_caves/protected_caves_service.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile.dart';
import 'package:speleoloc/services/silexgis/silexgis_protected_caves_consent.dart';
import 'package:speleoloc/services/silexgis/silexgis_upload_builder.dart';
import 'package:speleoloc/utils/app_logger.dart';

/// Caves another installation protects, about to reach one that does not have
/// their location yet.
class SilexgisProtectedCavesQuestion {
  const SilexgisProtectedCavesQuestion({
    required this.serverName,
    required this.titles,
    required this.marksMissing,
  });

  final String serverName;

  /// The caves known to be protected. Empty only while [marksMissing].
  final List<String> titles;

  /// Whether more of the caves on their way may be protected than are named:
  /// the marks of another installation are not all here.
  final bool marksMissing;
}

/// The caver's answer. [takeMarksAsComplete] says that the missing marks will
/// not come any more.
typedef SilexgisProtectedCavesAnswer = ({bool send, bool takeMarksAsComplete});

/// Asks the caver whether protected caves may go to another installation.
///
/// Implemented by the screen that started the run: a service never shows a
/// dialog. Null means nobody could be asked, or the question was left open,
/// and the caves stay for this run.
abstract interface class SilexgisProtectedCavesDecider {
  Future<SilexgisProtectedCavesAnswer?> askToSendProtectedCaves(
    SilexgisProtectedCavesQuestion question,
  );
}

/// Keeps caves that another installation protects from reaching this one
/// unless the caver agreed.
///
/// It is about the first time a location gets there: a cave this installation
/// does not have, or a new place with a position in one it has. What it has
/// already is not kept from it any more, and what it protects itself came
/// from it. Everything else of the upload goes on either way.
///
/// The answer is kept for the installation. While marks are missing it is for
/// this run only: a yes would otherwise cover caves nobody has named yet.
class SilexgisProtectedCavesGate {
  SilexgisProtectedCavesGate({
    required AppDatabase db,
    required SilexgisProfile profile,
    SilexgisProtectedCavesDecider? decider,
  }) : _db = db,
       _profile = profile,
       _decider = decider,
       _protectedCaves = ProtectedCavesService(db),
       _marks = LocationProtectionRepository(db),
       _consent = SilexgisProtectedCavesConsent(db);

  final AppDatabase _db;
  final SilexgisProfile _profile;
  final SilexgisProtectedCavesDecider? _decider;
  final ProtectedCavesService _protectedCaves;
  final LocationProtectionRepository _marks;
  final SilexgisProtectedCavesConsent _consent;
  static final _log = AppLogger.of('SilexgisProtectedCavesGate');

  /// How many caves this run kept back that a later one asks about again.
  /// Those the caver decided to keep are not among them.
  int get undecided => _undecided;
  int _undecided = 0;

  /// What must not go of [pending], with everything on this phone that hangs
  /// on it: a survey or a trip of a cave says where it is as well.
  Future<Set<Uuid>> keptBack(List<PendingUploadRow> pending) async {
    final newCaves = <Uuid>{
      for (final row in pending)
        if (_isNew(row) && row.entityTable == 'caves') row.entityUuid,
    };
    final newPlaces = <Uuid>{
      for (final row in pending)
        if (_isNew(row) &&
            row.entityTable == 'cave_places' &&
            row.row.geometry != null)
          row.entityUuid,
    };
    if (newCaves.isEmpty && newPlaces.isEmpty) return const <Uuid>{};
    final caveOf = <Uuid, Uuid>{
      for (final place in await _db.select(_db.cavePlaces).get())
        if (newPlaces.contains(place.uuid)) place.uuid: place.caveUuid,
    };

    final here = await _marks.serverKeyOf(_profile.profileUuid);
    final known = await _protectedCaves.protectedCavesIn(
      LeavingCaves({...newCaves, ...caveOf.values}),
      besides: here,
    );
    final guarded = {for (final cave in known) cave.uuid};
    // Marks that are not here only matter for caves nothing marks yet.
    final marksMissing =
        {...newCaves, ...caveOf.values}.any((c) => !guarded.contains(c)) &&
        !await _protectedCaves.coverage.isComplete(besides: here);
    if (known.isEmpty && !marksMissing) return const <Uuid>{};

    final earlier = await _consent.answerFor(_profile.profileUuid);
    final decided = earlier != null && !marksMissing;
    // An earlier no stands for the caves known to be protected, whatever is
    // answered about the others.
    final refused = earlier == false;
    final send = decided
        ? earlier
        : await _ask(
            refused ? const <ProtectedCave>[] : known,
            here,
            marksMissing: marksMissing,
          );
    if (send && !refused) return const <Uuid>{};

    // Not knowing counts as protected.
    bool stays(Uuid cave) => guarded.contains(cave) || (marksMissing && !send);
    final caves = newCaves.where(stays).toSet();
    final places = {
      for (final MapEntry(key: place, value: cave) in caveOf.entries)
        if (stays(cave)) place,
    };
    final kept = {...caves, for (final place in places) caveOf[place]!};
    if (!decided && !_answeredForGood) {
      _undecided = (refused ? kept.difference(guarded) : kept).length;
    }
    _log.info('${kept.length} protected cave(s) stay on this device');
    return {...caves, ...places, ...await _inside(caves)};
  }

  /// Whether the caver answered in this run, and the answer was kept.
  bool _answeredForGood = false;

  static bool _isNew(PendingUploadRow row) =>
      !row.isDelete && row.row.baseRevision == null;

  Future<bool> _ask(
    List<ProtectedCave> named,
    String here, {
    required bool marksMissing,
  }) async {
    final answer = await _decider?.askToSendProtectedCaves(
      SilexgisProtectedCavesQuestion(
        serverName: _profile.displayName,
        titles: [for (final cave in named) cave.title],
        marksMissing: marksMissing,
      ),
    );
    if (answer == null) return false;
    if (!marksMissing) {
      _answeredForGood = true;
      await _consent.remember(_profile.profileUuid, send: answer.send);
    } else if (answer.takeMarksAsComplete) {
      await _protectedCaves.coverage.takeAsComplete(besides: here);
    }
    return answer.send;
  }

  /// The areas, places, trips and scans of [caves].
  Future<Set<Uuid>> _inside(Set<Uuid> caves) async {
    final trips = {
      for (final trip in await _db.select(_db.caveTrips).get())
        if (caves.contains(trip.caveUuid)) trip.uuid,
    };
    return {
      ...trips,
      for (final area in await _db.select(_db.caveAreas).get())
        if (caves.contains(area.caveUuid)) area.uuid,
      for (final place in await _db.select(_db.cavePlaces).get())
        if (caves.contains(place.caveUuid)) place.uuid,
      for (final point in await _db.select(_db.caveTripPoints).get())
        if (trips.contains(point.caveTripUuid)) point.uuid,
    };
  }
}
