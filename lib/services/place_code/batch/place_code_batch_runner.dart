import 'package:drift/drift.dart' show Value;
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/place_code/batch/chunked_write_queue.dart';
import 'package:speleoloc/services/place_code/batch/place_code_batch_session.dart';
import 'package:speleoloc/services/place_code/batch/place_code_overwrite_policy.dart';
import 'package:speleoloc/services/place_code/place_code_service.dart';
import 'package:speleoloc/services/place_code/place_code_strategy.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/clock.dart';
import 'package:speleoloc/utils/uuid.dart';

/// Scope of a single batch run. See
/// `docs/features/place-code-identifiers.md`.
sealed class PlaceCodeBatchScope {
  const PlaceCodeBatchScope();
}

/// All cave places in the dataset.
class GlobalScope extends PlaceCodeBatchScope {
  const GlobalScope();
}

/// All cave places whose cave belongs to [surfaceAreaUuid].
class PerAreaScope extends PlaceCodeBatchScope {
  final Uuid surfaceAreaUuid;
  const PerAreaScope(this.surfaceAreaUuid);
}

/// All cave places belonging to [caveUuid].
class PerCaveScope extends PlaceCodeBatchScope {
  final Uuid caveUuid;
  const PerCaveScope(this.caveUuid);
}

/// Callback the runner invokes when the overwrite policy needs a
/// human decision for a specific (cave place, field) pair.
///
/// The UI layer typically displays a dialog and returns one of
/// [OverwriteDecision]. Tests inject a stub.
typedef OverwritePromptCallback =
    Future<OverwriteDecision> Function({
      required Uuid cavePlaceUuid,
      required OverwriteField field,
      required String? existing,
      required String computed,
    });

/// Progress callback called after each place is processed.
/// [current] is the 1-based index of the processed place;
/// [total] is the total number of places in the scope. The place's write may
/// still be queued for the next chunk when it is called.
typedef BatchProgressCallback = void Function(int current, int total);

/// Allows the caller to request an early stop of an in-progress batch.
///
/// The runner checks [isCancelled] before processing each cave place; the
/// writes already decided are still committed.
/// Call [cancel] from a "Stop" button to signal cancellation.
class BatchCancellationToken {
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  /// Request the batch to stop after the current place finishes.
  void cancel() => _cancelled = true;
}

/// One entry in the batch summary's skip/refuse breakdown.
class PlaceCodeBatchIssue {
  final Uuid cavePlaceUuid;
  final String reason;
  const PlaceCodeBatchIssue(this.cavePlaceUuid, this.reason);
}

/// Cave info entry used in Strategy-1 fallback reports.
class FallbackCaveInfo {
  final Uuid caveUuid;
  final String caveName;

  /// Number of cave places in this cave that triggered the fallback.
  final int placeCount;

  const FallbackCaveInfo({
    required this.caveUuid,
    required this.caveName,
    required this.placeCount,
  });
}

/// Aggregate result of a batch run.
class PlaceCodeBatchSummary {
  /// Number of cave places where at least one of PCI/QCRI was written.
  final int updated;

  /// Distinct number of caves that had at least one place updated.
  final int cavesUpdated;

  /// Number of places where the PCI was overwritten (had a non-null,
  /// non-empty value before the batch).
  final int overwritten;

  /// Total batch processing time in milliseconds.
  final int durationMs;

  /// Cave places skipped by the strategy itself (e.g. missing cave
  /// record) with the recorded reason.
  final List<PlaceCodeBatchIssue> skipped;

  /// Cave places where the user chose to keep an existing value.
  final List<PlaceCodeBatchIssue> refused;

  /// True when the run stopped early because the user picked
  /// "Cancel batch" on some prompt, pressed Stop, or the strategy
  /// returned an Abort.
  final bool cancelled;

  /// Aborts surfaced by strategies (e.g. missing dataset config).
  /// Listed separately from [skipped] because they typically stop the
  /// whole run.
  final List<PlaceCodeBatchIssue> aborted;

  /// Strategy-1: caves/places where the area segment was filled with
  /// zeros because the cave has no surface area.
  final List<FallbackCaveInfo> noSurfaceAreaFallbacks;

  /// Strategy-1: caves/places where the area segment was filled with
  /// nines because the surface area has no `general_area_identifier`.
  final List<FallbackCaveInfo> noIdentifierFallbacks;

  const PlaceCodeBatchSummary({
    required this.updated,
    required this.cavesUpdated,
    required this.overwritten,
    required this.durationMs,
    required this.skipped,
    required this.refused,
    required this.cancelled,
    required this.aborted,
    this.noSurfaceAreaFallbacks = const [],
    this.noIdentifierFallbacks = const [],
  });
}

/// Runs PCI + QCRI generation over a [PlaceCodeBatchScope].
///
/// Responsibilities:
/// - Resolve the scope to a list of cave places.
/// - For each: generate the PCI, compute the QCRI, and decide PCI vs.
///   QCRI writes through [PlaceCodeOverwritePolicy].
/// - When the policy raises [OverwriteAction.prompt], invoke the
///   injected [OverwritePromptCallback] and feed the answer back to
///   the policy.
/// - Write surviving values via [ICavePlaceRepository.updateCavePlace]
///   so change-log entries fire for both columns together.
///
/// Codes are generated through a [PlaceCodeBatchSession], which resolves
/// the strategy once and allocates against rows loaded once, so a batch
/// costs a bounded number of reads instead of a scan of the place table per
/// place. It assigns the same codes, in the same order, as generating the
/// places one at a time through [PlaceCodeService]. Writes are queued and
/// committed [writeChunkSize] to a transaction, and the queue is emptied
/// before every prompt, so no transaction stays open while the user decides.
class PlaceCodeBatchRunner {
  static const int defaultWriteChunkSize = 200;

  static final _log = AppLogger.of('PlaceCodeBatchRunner');

  /// How long the batch computes before it lets a frame and a tap on Stop
  /// through; generation against the snapshot never waits on the database.
  static const Duration _yieldEvery = Duration(milliseconds: 12);

  final AppDatabase _db;
  final PlaceCodeService _service;
  final ICavePlaceRepository _repository;
  final Clock _clock;
  final int writeChunkSize;

  PlaceCodeBatchRunner(
    this._db,
    this._service,
    this._repository, {
    Clock clock = const SystemClock(),
    this.writeChunkSize = defaultWriteChunkSize,
  }) : _clock = clock;

  Future<PlaceCodeBatchSummary> run({
    required PlaceCodeBatchScope scope,
    required OverwritePromptCallback onPrompt,
    BatchProgressCallback? onProgress,
    BatchCancellationToken? cancellationToken,
  }) async {
    final policy = PlaceCodeOverwritePolicy();
    var updated = 0;
    var overwritten = 0;
    final skipped = <PlaceCodeBatchIssue>[];
    final refused = <PlaceCodeBatchIssue>[];
    final aborted = <PlaceCodeBatchIssue>[];
    final updatedCaves = <Uuid>{};

    // Strategy-1 fallback tracking: caveUuid → placeCount
    final noSurfaceAreaMap = <Uuid, int>{};
    final noIdentifierMap = <Uuid, int>{};

    final stopwatch = Stopwatch()..start();
    // One read transaction, so the places to code and the rows they are
    // coded against are the same state of the database.
    final (places, session) = await _db.transaction(
      () async => (await _loadScope(scope), await _service.openBatch()),
    );
    final total = places.length;
    final writes = ChunkedWriteQueue(_db, chunkSize: writeChunkSize);
    final sinceYield = Stopwatch()..start();

    try {
      for (var i = 0; i < total; i++) {
        final place = places[i];
        final isCancelled =
            policy.isCancelled || (cancellationToken?.isCancelled ?? false);
        if (isCancelled) break;

        if (sinceYield.elapsed >= _yieldEvery) {
          await Future<void>.delayed(Duration.zero);
          sinceYield.reset();
        }

        final result = await session.generatePci(
          caveUuid: place.caveUuid,
          cavePlaceUuid: place.uuid,
          isMainEntrance: place.isMainEntrance == 1,
        );
        for (final write in session.takeCaveIndexWrites()) {
          await writes.add(write);
        }

        String? resultPci;
        switch (result) {
          case PlaceCodeGenerationSkipped(:final reason):
            skipped.add(PlaceCodeBatchIssue(place.uuid, reason.name));
            onProgress?.call(i + 1, total);
            continue;
          case PlaceCodeGenerationAborted(:final reason):
            aborted.add(PlaceCodeBatchIssue(place.uuid, reason.name));
            await writes.flush();
            stopwatch.stop();
            // Aborts indicate a dataset-level config problem; stop.
            return PlaceCodeBatchSummary(
              updated: updated,
              cavesUpdated: updatedCaves.length,
              overwritten: overwritten,
              durationMs: stopwatch.elapsedMilliseconds,
              skipped: skipped,
              refused: refused,
              cancelled: true,
              aborted: aborted,
              noSurfaceAreaFallbacks: _buildFallbackList(
                noSurfaceAreaMap,
                session,
              ),
              noIdentifierFallbacks: _buildFallbackList(
                noIdentifierMap,
                session,
              ),
            );
          case PlaceCodeGenerationOk(:final pci):
            resultPci = pci;
          case PlaceCodeGenerationFallback(:final pci, :final fallback):
            resultPci = pci;
            final caveUuid = place.caveUuid;
            if (fallback == FallbackReason.noSurfaceArea) {
              noSurfaceAreaMap[caveUuid] =
                  (noSurfaceAreaMap[caveUuid] ?? 0) + 1;
            } else {
              noIdentifierMap[caveUuid] = (noIdentifierMap[caveUuid] ?? 0) + 1;
            }
        }

        final resolvedPci = resultPci;
        final newQcri = session.computeQcri(
          resolvedPci,
          cavePlaceUuid: place.uuid,
          isEntrance: place.isEntrance == 1,
        );

        // ----- decide PCI -----
        var writePci = false;
        final pciAction = policy.decide(
          field: OverwriteField.pci,
          existing: place.placeCodeIdentifier,
          computed: resolvedPci,
        );
        switch (pciAction) {
          case OverwriteAction.write:
            writePci = true;
          case OverwriteAction.skip:
            // No-op (either equal to existing, or kept-all earlier).
            break;
          case OverwriteAction.cancel:
            break;
          case OverwriteAction.prompt:
            await writes.flush();
            final decision = await onPrompt(
              cavePlaceUuid: place.uuid,
              field: OverwriteField.pci,
              existing: place.placeCodeIdentifier,
              computed: resolvedPci,
            );
            final after = policy.recordDecision(
              field: OverwriteField.pci,
              decision: decision,
            );
            if (after == OverwriteAction.write) {
              writePci = true;
            } else if (after == OverwriteAction.cancel) {
              refused.add(
                PlaceCodeBatchIssue(place.uuid, 'cancelled_at_pci_prompt'),
              );
              break;
            } else {
              refused.add(PlaceCodeBatchIssue(place.uuid, 'pci_kept'));
            }
        }
        if (policy.isCancelled || (cancellationToken?.isCancelled ?? false)) {
          break;
        }

        // ----- decide QCRI -----
        var writeQcri = false;
        final qcriAction = policy.decide(
          field: OverwriteField.qcri,
          existing: place.qrCodeResourceIdentifier,
          computed: newQcri,
        );
        switch (qcriAction) {
          case OverwriteAction.write:
            writeQcri = true;
          case OverwriteAction.skip:
            break;
          case OverwriteAction.cancel:
            break;
          case OverwriteAction.prompt:
            await writes.flush();
            final decision = await onPrompt(
              cavePlaceUuid: place.uuid,
              field: OverwriteField.qcri,
              existing: place.qrCodeResourceIdentifier,
              computed: newQcri,
            );
            final after = policy.recordDecision(
              field: OverwriteField.qcri,
              decision: decision,
            );
            if (after == OverwriteAction.write) {
              writeQcri = true;
            } else if (after == OverwriteAction.cancel) {
              refused.add(
                PlaceCodeBatchIssue(place.uuid, 'cancelled_at_qcri_prompt'),
              );
              break;
            } else {
              refused.add(PlaceCodeBatchIssue(place.uuid, 'qcri_kept'));
            }
        }
        if (policy.isCancelled || (cancellationToken?.isCancelled ?? false)) {
          break;
        }

        if (!writePci && !writeQcri) {
          onProgress?.call(i + 1, total);
          continue;
        }

        // Track overwrite: PCI had a non-empty value before this batch.
        if (writePci) {
          final prev = place.placeCodeIdentifier;
          if (prev != null && prev.isNotEmpty) overwritten++;
        }

        // Single update carrying both fields when needed.
        var patch = CavePlacesCompanion(updatedAt: Value(_clock.nowMs()));
        if (writePci) {
          patch = patch.copyWith(placeCodeIdentifier: Value(resolvedPci));
        }
        if (writeQcri) {
          patch = patch.copyWith(qrCodeResourceIdentifier: Value(newQcri));
        }
        session.recordWrite(
          place.uuid,
          pci: writePci ? resolvedPci : null,
          qcri: writeQcri ? newQcri : null,
        );
        await writes.add(() => _repository.updateCavePlace(place.uuid, patch));
        updated++;
        updatedCaves.add(place.caveUuid);
        onProgress?.call(i + 1, total);
      }
    } catch (_) {
      // Commits what was decided before the error, as when every place was
      // committed on its own. A write failing in this flush must not hide
      // the error that stopped the batch, so it is only logged.
      try {
        await writes.flush();
      } catch (e, st) {
        _log.warning('a queued write failed after the batch stopped', e, st);
      }
      rethrow;
    }
    await writes.flush();

    stopwatch.stop();
    return PlaceCodeBatchSummary(
      updated: updated,
      cavesUpdated: updatedCaves.length,
      overwritten: overwritten,
      durationMs: stopwatch.elapsedMilliseconds,
      skipped: skipped,
      refused: refused,
      cancelled:
          policy.isCancelled || (cancellationToken?.isCancelled ?? false),
      aborted: aborted,
      noSurfaceAreaFallbacks: _buildFallbackList(noSurfaceAreaMap, session),
      noIdentifierFallbacks: _buildFallbackList(noIdentifierMap, session),
    );
  }

  /// Converts a caveUuid→placeCount map into a list of [FallbackCaveInfo],
  /// naming each cave from the batch's snapshot.
  List<FallbackCaveInfo> _buildFallbackList(
    Map<Uuid, int> map,
    PlaceCodeBatchSession session,
  ) => [
    for (final entry in map.entries)
      FallbackCaveInfo(
        caveUuid: entry.key,
        caveName: session.caveTitle(entry.key) ?? entry.key.toString(),
        placeCount: entry.value,
      ),
  ];

  Future<List<CavePlace>> _loadScope(PlaceCodeBatchScope scope) async {
    switch (scope) {
      case GlobalScope():
        return _db.select(_db.cavePlaces).get();
      case PerCaveScope(:final caveUuid):
        return (_db.select(
          _db.cavePlaces,
        )..where((cp) => cp.caveUuid.equalsValue(caveUuid))).get();
      case PerAreaScope(:final surfaceAreaUuid):
        // Cave places whose cave's surface_area_uuid matches.
        final caves = await (_db.select(
          _db.caves,
        )..where((c) => c.surfaceAreaUuid.equalsValue(surfaceAreaUuid))).get();
        if (caves.isEmpty) return const [];
        final ids = caves.map((c) => c.uuid).toList();
        return (_db.select(
          _db.cavePlaces,
        )..where((cp) => cp.caveUuid.isInValues(ids))).get();
    }
  }
}
