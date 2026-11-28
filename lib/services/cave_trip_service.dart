import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:speleoloc/data/repositories/cave_trip_store.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/trip_log_method.dart';
import 'package:speleoloc/services/trip_log_renderer.dart';
import 'package:speleoloc/services/trip_log_update.dart';
import 'package:speleoloc/services/trip_record_outcome.dart';
import 'package:speleoloc/utils/app_exceptions.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/clock.dart';
import 'package:speleoloc/utils/constants.dart';

/// A window edit that would give a trip still recording an end time. The
/// screen words it itself, so it matches on the type, not the message.
class TripEndOnLiveTripException extends ValidationException {
  const TripEndOnLiveTripException()
    : super('Cannot set an end time on a live trip');
}

/// A window edit that would end a trip before it starts.
class TripWindowInvertedException extends ValidationException {
  const TripWindowInvertedException()
    : super('A trip cannot end before it starts');
}

/// Restarting a trip while a different one is recording.
class TripRestartBlockedException extends ValidationException {
  const TripRestartBlockedException()
    : super('Another trip is recording; stop it before restarting this one');
}

class CaveTripService {
  CaveTripService(
    this._db,
    this._logger,
    this._currentUser,
    this._configRepo, {
    Clock clock = const SystemClock(),
  }) : _clock = clock,
       _tripRows = CaveTripStore(_db),
       _renderer = TripLogRenderer(_db);

  final AppDatabase _db;
  final CaveTripStore _tripRows;
  final ChangeLogger _logger;
  final CurrentUserService _currentUser;
  final IConfigurationRepository _configRepo;
  final Clock _clock;
  final TripLogRenderer _renderer;

  final ValueNotifier<Uuid?> activeTripIdNotifier = ValueNotifier<Uuid?>(null);
  final ValueNotifier<bool> isPausedNotifier = ValueNotifier<bool>(false);

  Future<void> initActiveTrip() async {
    try {
      final row = await (_db.select(
        _db.configurations,
      )..where((c) => c.title.equals(activeTripConfigKey))).getSingleOrNull();
      final parsed = Uuid.tryParse(row?.value);
      if (parsed != null) {
        // Look up the specific trip stored in config to verify it is still
        // unended.  Using getActiveTrip() (most-recent-unended) was wrong:
        // a different orphaned trip could satisfy that query while the config
        // trip has already been ended, or vice-versa.
        final trip =
            await (_db.select(_db.caveTrips)..where(
                  (t) => t.uuid.equalsValue(parsed) & t.tripEndedAt.isNull(),
                ))
                .getSingleOrNull();
        activeTripIdNotifier.value = trip != null ? parsed : null;
        if (trip == null) await _clearConfig();
      }
      await _restorePause();
    } catch (e, st) {
      log.warning('initActiveTrip failed; leaving active trip unset', e, st);
    }
  }

  /// Takes the pause back up only when it names the trip that is active
  /// now; any other stored pause was left behind and is dropped.
  Future<void> _restorePause() async {
    final active = activeTripIdNotifier.value;
    final stored = Uuid.tryParse(
      await _configRepo.readString(pausedTripConfigKey),
    );
    final paused = active != null && stored == active;
    isPausedNotifier.value = paused;
    if (stored != null && !paused) await _clearPause();
  }

  /// Drops the active trip when its row is gone or ended — deleted or ended
  /// by a sync, removed with its cave. Recording into it would otherwise
  /// fail on every scan, and the cave pages would keep hiding "Start trip".
  Future<void> reconcileActiveTrip() async {
    final id = activeTripIdNotifier.value;
    if (id == null) return;
    try {
      final trip =
          await (_db.select(_db.caveTrips)
                ..where((t) => t.uuid.equalsValue(id) & t.tripEndedAt.isNull()))
              .getSingleOrNull();
      // A trip started or stopped while the row was read is left to that.
      if (trip != null || activeTripIdNotifier.value != id) return;
      log.info('active trip $id is gone or ended; no trip is active now');
      await _clearConfig();
      activeTripIdNotifier.value = null;
      isPausedNotifier.value = false;
      await _clearPause();
    } catch (e, st) {
      log.warning('reconcileActiveTrip failed', e, st);
    }
  }

  /// Starts a new trip in [caveUuid] and makes it the one recording here.
  ///
  /// Refused while another trip is recording, for the same reason as
  /// [restartTrip]: the running trip would stay open with nothing tracking
  /// it.
  Future<Uuid> startTrip(Uuid caveUuid, String title) async {
    if (activeTripIdNotifier.value != null) {
      throw const ValidationException(
        'Another trip is recording; stop it before starting a new one',
      );
    }
    isPausedNotifier.value = false;
    await _clearPause();
    final author = await _currentUser.currentOrSystem();
    final tripUuid = await _tripRows.insertCaveTrip(
      caveUuid: caveUuid,
      title: title,
      startedAt: _clock.nowMs(),
      authorUuid: author,
      deviceUuid: _currentUser.deviceUuid.value,
    );
    await _logger.logInsert('cave_trips', tripUuid);
    await _saveConfig(tripUuid);
    activeTripIdNotifier.value = tripUuid;
    await _regenerateLog(tripUuid);
    return tripUuid;
  }

  /// Reactivates an already-ended trip in-place (updates its row instead of
  /// inserting a new one). The title is unchanged.
  ///
  /// Refused while a different trip is recording: taking over the active
  /// slot would leave that trip open with nothing tracking it, and no
  /// screen could end it any more.
  Future<void> restartTrip(Uuid tripUuid) async {
    final running = activeTripIdNotifier.value;
    if (running != null && running != tripUuid) {
      throw const TripRestartBlockedException();
    }
    isPausedNotifier.value = false;
    await _clearPause();
    final author = await _currentUser.currentOrSystem();
    final old = await _tripRow(tripUuid);
    await _tripRows.restartCaveTrip(tripUuid, authorUuid: author);
    final updated = await _tripRow(tripUuid);
    if (old != null && updated != null) {
      await _logger.logUpdate(
        'cave_trips',
        tripUuid,
        oldValues: {
          'trip_started_at': old.tripStartedAt,
          'trip_ended_at': old.tripEndedAt,
        },
        newValues: {
          'trip_started_at': updated.tripStartedAt,
          'trip_ended_at': updated.tripEndedAt,
        },
      );
    }
    await _saveConfig(tripUuid);
    activeTripIdNotifier.value = tripUuid;
    await _regenerateLog(tripUuid);
  }

  /// Ends [tripUuid], or the trip recording on this device when none is
  /// named. A screen showing one trip passes its id, so its Stop can never
  /// end a different trip than the one on screen. Only ending the active
  /// trip clears the active-trip state; an open trip that is not the active
  /// one is ended on its own. A trip that has already ended keeps its end
  /// time.
  Future<void> stopTrip([Uuid? tripUuid]) async {
    final active = activeTripIdNotifier.value;
    final id = tripUuid ?? active;
    final old = id == null ? null : await _tripRow(id);
    if (id != null && old != null && old.tripEndedAt == null) {
      final author = await _currentUser.currentOrSystem();
      await _tripRows.endCaveTrip(id, authorUuid: author);
      final updated = await _tripRow(id);
      if (updated != null) {
        await _logger.logUpdate(
          'cave_trips',
          id,
          oldValues: {'trip_ended_at': old.tripEndedAt},
          newValues: {'trip_ended_at': updated.tripEndedAt},
        );
      }
      await _appendForNewEvent(id);
    }
    if (id != active) return;
    await _clearConfig();
    activeTripIdNotifier.value = null;
    isPausedNotifier.value = false;
    await _clearPause();
  }

  /// While paused, [recordPoint] is suppressed. The pause is stored next to
  /// the active trip, so it survives the app being killed underground and is
  /// taken back up by [initActiveTrip]; it does not appear in the
  /// regenerated trip log.
  ///
  /// [tripUuid], when given, must be the active trip; for any other trip
  /// nothing happens, since only the active trip has a pause to change.
  Future<void> pauseTrip([Uuid? tripUuid]) async {
    final id = activeTripIdNotifier.value;
    if (id == null || isPausedNotifier.value) return;
    if (tripUuid != null && tripUuid != id) return;
    isPausedNotifier.value = true;
    try {
      await _configRepo.writeString(pausedTripConfigKey, id.toString());
    } catch (e, st) {
      // Scans stay suppressed for as long as the app runs; only a restart
      // would bring the trip back recording.
      log.warning('could not store the pause of trip $id', e, st);
    }
  }

  Future<void> resumeTrip([Uuid? tripUuid]) async {
    final id = activeTripIdNotifier.value;
    if (id == null || !isPausedNotifier.value) return;
    if (tripUuid != null && tripUuid != id) return;
    isPausedNotifier.value = false;
    await _clearPause();
  }

  /// Adds a live-scan point at [cavePlaceUuid] to the active trip and says
  /// what happened, so callers never confirm a point that a pause dropped.
  Future<TripRecordOutcome> recordPoint(
    Uuid cavePlaceUuid, {
    String? placeTitle,
  }) async {
    final id = activeTripIdNotifier.value;
    if (id == null) return TripRecordOutcome.noActiveTrip;
    if (isPausedNotifier.value) return TripRecordOutcome.paused;
    try {
      final author = await _currentUser.currentOrSystem();
      final pointUuid = await _tripRows.insertTripPoint(
        tripUuid: id,
        cavePlaceUuid: cavePlaceUuid,
        authorUuid: author,
      );
      await _logger.logInsert('cave_trip_points', pointUuid);
      await _appendForNewEvent(id);
      return TripRecordOutcome.recorded;
    } catch (e, st) {
      log.warning('recordPoint failed (cavePlace=$cavePlaceUuid)', e, st);
      return TripRecordOutcome.failed;
    }
  }

  /// Adds a point to [tripUuid] at an explicit [at] time — the manual
  /// equivalent of a scan, for a stop that was missed or scanned late.
  ///
  /// Unlike [recordPoint] it addresses a trip by id, so ended trips can be
  /// corrected too, and it ignores the paused flag (pausing suppresses
  /// live scanning, not deliberate editing). Throws
  /// [DuplicateEntryException] when the trip already holds that place at
  /// that exact millisecond.
  Future<Uuid> addPointAt({
    required Uuid tripUuid,
    required Uuid cavePlaceUuid,
    required DateTime at,
    String? notes,

    /// What happens to the trip's log; by default, what the user's setting
    /// says. [TripLogUpdate.leaveToCaller] when several changes are made in
    /// a row and the caller settles the log once, with [settleLog].
    TripLogUpdate? logUpdate,
  }) async {
    final author = await _currentUser.currentOrSystem();
    final pointUuid = await _mapUniqueViolation(
      () => _tripRows.insertTripPoint(
        tripUuid: tripUuid,
        cavePlaceUuid: cavePlaceUuid,
        notes: notes,
        authorUuid: author,
        scannedAt: at.millisecondsSinceEpoch,
      ),
    );
    await _logger.logInsert('cave_trip_points', pointUuid);
    await settleLog(tripUuid, await resolveLogUpdate(logUpdate));
    return pointUuid;
  }

  /// Moves an already-recorded point to [at]. Throws
  /// [DuplicateEntryException] on a collision with a sibling point at the
  /// same place. No-op when the point is gone.
  Future<void> updatePointTime(
    Uuid pointUuid,
    DateTime at, {

    /// What happens to the trip's log; by default, what the user's setting
    /// says. [TripLogUpdate.leaveToCaller] when several changes are made in
    /// a row and the caller settles the log once, with [settleLog].
    TripLogUpdate? logUpdate,
  }) async {
    final old = await _tripRows.getTripPoint(pointUuid);
    if (old == null) return;
    final author = await _currentUser.currentOrSystem();
    final scannedAt = at.millisecondsSinceEpoch;
    await _mapUniqueViolation(
      () => _tripRows.updateTripPointScannedAt(
        pointUuid,
        scannedAt,
        authorUuid: author,
      ),
    );
    await _logger.logUpdate(
      'cave_trip_points',
      pointUuid,
      oldValues: {'scanned_at': old.scannedAt},
      newValues: {'scanned_at': scannedAt},
    );
    await settleLog(old.caveTripUuid, await resolveLogUpdate(logUpdate));
  }

  /// Removes a recorded point. The tombstone carries the same columns as
  /// the per-point tombstones written by a whole-trip delete, so peers
  /// resolve the removal identically. No-op when the point is gone.
  Future<void> deletePoint(
    Uuid pointUuid, {

    /// What happens to the trip's log; by default, what the user's setting
    /// says. [TripLogUpdate.leaveToCaller] when several changes are made in
    /// a row and the caller settles the log once, with [settleLog].
    TripLogUpdate? logUpdate,
  }) async {
    final point = await _tripRows.getTripPoint(pointUuid);
    if (point == null) return;
    // Snapshot the media links the cascade removes before dropping them:
    // sync propagates deletes per-uuid, so a link without its own tombstone
    // survives on peers and fails their deferred-FK check on import.
    final mediaLinks = await _tripRows.getTripPointDocumentLinks(pointUuid);
    await _db.transaction(() async {
      await _tripRows.deleteTripPointDocumentLinks(pointUuid);
      await _tripRows.deleteTripPoint(pointUuid);
    });
    for (final l in mediaLinks) {
      await _logger.logDelete(
        'documentation_files_to_cave_trip_points',
        l.uuid,
        oldValues: {
          'documentation_file_uuid': l.documentationFileUuid,
          'cave_trip_point_uuid': l.caveTripPointUuid,
        },
      );
    }
    await _logger.logDelete(
      'cave_trip_points',
      pointUuid,
      oldValues: {
        'cave_trip_uuid': point.caveTripUuid,
        'cave_place_uuid': point.cavePlaceUuid,
      },
    );
    await settleLog(point.caveTripUuid, await resolveLogUpdate(logUpdate));
  }

  /// Moves the trip's recorded window, for when the media import shows the
  /// caver entered or left at a different moment than the one recorded.
  ///
  /// Only the ends passed are written. Never used to end a live trip —
  /// `stopTrip` owns that, together with the active-trip config — so an
  /// [endedAt] for a trip that has not ended is refused rather than
  /// silently ending it.
  Future<void> updateTripWindow(
    Uuid tripUuid, {
    DateTime? startedAt,
    DateTime? endedAt,

    /// What happens to the trip's log; by default, what the user's setting
    /// says. [TripLogUpdate.leaveToCaller] when several changes are made in
    /// a row and the caller settles the log once, with [settleLog].
    TripLogUpdate? logUpdate,
  }) async {
    final old = await _tripRow(tripUuid);
    if (old == null) return;
    if (endedAt != null && old.tripEndedAt == null) {
      throw const TripEndOnLiveTripException();
    }
    final newStart = startedAt?.millisecondsSinceEpoch ?? old.tripStartedAt;
    final newEnd = endedAt?.millisecondsSinceEpoch ?? old.tripEndedAt;
    if (newEnd != null && newEnd < newStart) {
      throw const TripWindowInvertedException();
    }
    await _tripRows.updateCaveTripWindow(
      tripUuid,
      startedAt: startedAt?.millisecondsSinceEpoch,
      endedAt: endedAt?.millisecondsSinceEpoch,
      authorUuid: await _currentUser.currentOrSystem(),
    );
    final updated = await _tripRow(tripUuid);
    if (updated != null) {
      await _logger.logUpdate(
        'cave_trips',
        tripUuid,
        oldValues: {
          'trip_started_at': old.tripStartedAt,
          'trip_ended_at': old.tripEndedAt,
        },
        newValues: {
          'trip_started_at': updated.tripStartedAt,
          'trip_ended_at': updated.tripEndedAt,
        },
      );
    }
    await settleLog(tripUuid, await resolveLogUpdate(logUpdate));
  }

  /// Whether editing points regenerates the log — the user's setting.
  Future<bool> regeneratesLogOnEdit() =>
      _currentUser.getTripLogRegenerateOnEdit();

  /// [requested], or what the user's setting says when nothing was.
  Future<TripLogUpdate> resolveLogUpdate(TripLogUpdate? requested) async =>
      requested ??
      (await regeneratesLogOnEdit()
          ? TripLogUpdate.regenerate
          : TripLogUpdate.markStale);

  /// Whether regenerating [tripUuid]'s log now would change its text: it
  /// holds something its points would not render — text typed by hand, or
  /// changes it has fallen behind. Regenerating loses that, so screens ask
  /// before doing it.
  Future<bool> regenerationWouldChangeLog(Uuid tripUuid) async {
    final trip = await _tripRow(tripUuid);
    if (trip == null) return false;
    return await _render(tripUuid) != (trip.log ?? '');
  }

  /// Brings the log in line after its points changed, as [update] says.
  Future<void> settleLog(Uuid tripUuid, TripLogUpdate update) async {
    switch (update) {
      case TripLogUpdate.regenerate:
        await _regenerateLog(tripUuid);
      case TripLogUpdate.markStale:
        await _markLogStale(tripUuid);
      case TripLogUpdate.leaveToCaller:
        return;
    }
  }

  /// Rewrites the log from the points because the user asked, clearing any
  /// out-of-date mark. Logged as its own change: nothing else in that turn
  /// would put it in front of the sync upload gate.
  Future<void> regenerateLog(Uuid tripUuid) async {
    final old = await _tripRow(tripUuid);
    await _regenerateLog(tripUuid);
    final updated = await _tripRow(tripUuid);
    if (old != null && updated != null) {
      await _logger.logUpdate(
        'cave_trips',
        tripUuid,
        oldValues: {'log': old.log, 'log_stale_since': old.logStaleSince},
        newValues: {
          'log': updated.log,
          'log_stale_since': updated.logStaleSince,
        },
      );
    }
  }

  /// Accepts the log as it stands although its points changed: the user has
  /// brought it up to date by hand, or wants it as written.
  Future<void> keepLogAsWritten(Uuid tripUuid) async {
    final old = await _tripRow(tripUuid);
    if (old == null || old.logStaleSince == null) return;
    await _tripRows.setTripLogStaleSince(tripUuid, null);
    await _logger.logUpdate(
      'cave_trips',
      tripUuid,
      oldValues: {'log_stale_since': old.logStaleSince},
      newValues: {'log_stale_since': null},
    );
  }

  Future<void> _markLogStale(Uuid tripUuid) async {
    final trip = await _tripRow(tripUuid);
    // Already behind: the moment it first fell behind is the one to keep.
    if (trip == null || trip.logStaleSince != null) return;
    final now = _clock.nowMs();
    await _tripRows.setTripLogStaleSince(tripUuid, now);
    await _logger.logUpdate(
      'cave_trips',
      tripUuid,
      oldValues: {'log_stale_since': null},
      newValues: {'log_stale_since': now},
    );
  }

  /// UNIQUE(cave_trip_uuid, cave_place_uuid, scanned_at) is the only
  /// constraint manual point editing can trip. Drift surfaces it as
  /// message text only, so translate it into the typed exception screens
  /// already catch.
  Future<T> _mapUniqueViolation<T>(Future<T> Function() body) async {
    try {
      return await body();
    } catch (e, st) {
      if (e.toString().contains('UNIQUE constraint failed')) {
        throw DuplicateEntryException(
          'A point for this place already exists at that time',
          cause: e,
          stackTrace: st,
        );
      }
      rethrow;
    }
  }

  /// `textContent` is accepted for backwards compatibility with callers but
  /// is no longer written into the trip log — the renderer cannot recover
  /// it on subsequent re-renders. Document text is preserved in the
  /// `documentation_files` table (file content on disk) and is reachable
  /// from the document itself.
  Future<TripRecordOutcome> linkDocument(
    Uuid docUuid, {
    String? documentTitle,
    String? textContent,
  }) async {
    final id = activeTripIdNotifier.value;
    if (id == null) return TripRecordOutcome.noActiveTrip;
    if (isPausedNotifier.value) return TripRecordOutcome.paused;
    try {
      final author = await _currentUser.currentOrSystem();
      final link = await _tripRows.linkDocumentToTrip(
        docUuid,
        id,
        authorUuid: author,
      );
      // Already linked: nothing happened that the log or a sync should see.
      if (link == null) return TripRecordOutcome.recorded;
      await _logger.logInsert('documentation_files_to_cave_trips', link);
      await _appendForNewEvent(id);
      return TripRecordOutcome.recorded;
    } catch (e, st) {
      log.warning('linkDocument failed (doc=$docUuid)', e, st);
      return TripRecordOutcome.failed;
    }
  }

  Future<CaveTrip?> getActiveTrip() => _tripRows.getActiveTrip();

  Future<CaveTrip?> _tripRow(Uuid tripUuid) => (_db.select(
    _db.caveTrips,
  )..where((t) => t.uuid.equalsValue(tripUuid))).getSingleOrNull();

  /// Returns the cave UUID of the currently tracked active trip, or [null]
  /// when no trip is active.  Uses [activeTripIdNotifier] as the single source
  /// of truth — consistent with what the UI displays — rather than a raw
  /// "any unended trip" DB query which can return orphaned rows.
  Future<Uuid?> getActiveTripCaveId() async {
    final id = activeTripIdNotifier.value;
    if (id == null) return null;
    final trip = await (_db.select(
      _db.caveTrips,
    )..where((t) => t.uuid.equalsValue(id))).getSingleOrNull();
    return trip?.caveUuid;
  }

  /// Re-renders the full trip log for [tripUuid] using the user's active
  /// generation method and overwrites `cave_trips.log`. Called only on
  /// structural changes (start, restart) and on explicit method switch.
  /// Failures are swallowed to avoid breaking the event handler that
  /// triggered the regeneration.
  Future<void> _regenerateLog(Uuid tripUuid) async {
    try {
      await _tripRows.writeRenderedTripLog(tripUuid, await _render(tripUuid));
    } catch (e, st) {
      log.warning('regenerateLog failed (trip=$tripUuid)', e, st);
    }
  }

  /// The log [tripUuid]'s recorded events render to with the active method.
  Future<String> _render(Uuid tripUuid) async {
    final method = await _currentUser.getTripLogMethod();
    final events = await _renderer.loadEvents(tripUuid);
    return _renderer.render(events, method);
  }

  /// Appends the rendered text for the most recently added event to
  /// `cave_trips.log`, preserving any free-form text the user has typed.
  ///
  /// Uses `TripLogRenderer.renderTailDelta` to render only the last event's
  /// line (O(1) for raw/classic, O(N) bounded counting for journal).
  /// Rendering all N events twice (before + after) per call would give O(N²)
  /// over the trip's lifetime.
  /// Narrative method still requires a full regen because its paragraph
  /// grouping can't be performed from the tail alone.
  Future<void> _appendForNewEvent(Uuid tripUuid) async {
    try {
      final method = await _currentUser.getTripLogMethod();
      final events = await _renderer.loadEvents(tripUuid);
      if (events.isEmpty) return;

      final trip = await _tripRow(tripUuid);
      final current = trip?.log ?? '';

      final delta = _renderer.renderTailDelta(events, method);
      if (delta == null) {
        await _rerenderGeneratedPart(tripUuid, current, events, method);
        return;
      }

      if (current.isEmpty) {
        // First event — write the delta as-is (no leading separator).
        await _tripRows.updateTripLog(tripUuid, delta);
      } else if (current.endsWith(delta)) {
        // Already appended (e.g. retry / duplicate call) — no-op.
        return;
      } else {
        await _tripRows.updateTripLog(tripUuid, '$current\n$delta');
      }
    } catch (e, st) {
      log.warning('appendForNewEvent failed (trip=$tripUuid)', e, st);
    }
  }

  /// For a method that cannot append (narrative regroups its paragraphs
  /// as events arrive): re-renders the generated part of the log and keeps
  /// whatever the caver typed after it. The generated part is recognised as
  /// the render of every event but the newest; a log that no longer starts
  /// with it was reworded by hand, so it is left as written and marked
  /// behind its points instead of being overwritten.
  Future<void> _rerenderGeneratedPart(
    Uuid tripUuid,
    String current,
    List<TripLogEvent> events,
    TripLogMethod method,
  ) async {
    final full = _renderer.render(events, method);
    if (current == full) return;
    final previous = events.length > 1
        ? _renderer.render(events.sublist(0, events.length - 1), method)
        : '';
    if (current.isEmpty ||
        previous.isNotEmpty && current.startsWith(previous)) {
      final typed = current.isEmpty ? '' : current.substring(previous.length);
      await _tripRows.updateTripLog(tripUuid, '$full$typed');
    } else {
      await _markLogStale(tripUuid);
    }
  }

  /// Public hook called by the trip log page after the user picks a new
  /// method. Persists the choice and rewrites the log.
  ///
  /// Unlike the internal [_regenerateLog]/[_appendForNewEvent] calls (whose
  /// log rewrites ride on the change-log entry of the structural event that
  /// triggered them), a method switch is the only mutation of its turn, so
  /// it writes its own update entry — otherwise the rewritten log would
  /// never trip the sync upload gate.
  Future<void> regenerateLogWithMethod(
    Uuid tripUuid,
    TripLogMethod method,
  ) async {
    await _currentUser.setTripLogMethod(method);
    await regenerateLog(tripUuid);
  }

  Future<void> _saveConfig(Uuid tripUuid) {
    return _configRepo.writeString(activeTripConfigKey, tripUuid.toString());
  }

  Future<void> _clearConfig() {
    return _configRepo.delete(activeTripConfigKey);
  }

  /// Never throws: the recording state the caver chose has already taken
  /// effect, and a pause row left behind names its own trip, so the next
  /// start-up drops it unless that same trip is active again.
  Future<void> _clearPause() async {
    try {
      await _configRepo.delete(pausedTripConfigKey);
    } catch (e, st) {
      log.warning('could not clear the stored trip pause', e, st);
    }
  }

  static final _suffixRe = RegExp(r'\s+\[\d+\]$');

  static String uniqueTripTitle(String proposed, List<String> existingTitles) {
    final titles = existingTitles.toSet();
    if (!titles.contains(proposed)) return proposed;
    final base = proposed.replaceAll(_suffixRe, '');
    for (int i = 2; ; i++) {
      final candidate = '$base [$i]';
      if (!titles.contains(candidate)) return candidate;
    }
  }
}
