import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/silexgis/model/silexgis_capabilities.dart';
import 'package:speleoloc/services/silexgis/model/silexgis_problem.dart';
import 'package:speleoloc/services/silexgis/model/sync_feature_row.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_batch.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_result.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_contract.dart';
import 'package:speleoloc/services/silexgis/silexgis_exception.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_row_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_sync_api.dart';
import 'package:speleoloc/services/silexgis/silexgis_upload_in_flight.dart';
import 'package:speleoloc/services/silexgis/silexgis_upload_builder.dart';
import 'package:speleoloc/services/silexgis/silexgis_upload_part.dart';
import 'package:speleoloc/utils/app_logger.dart';

/// One row the server would not take, kept for the caver to look at.
class SilexgisRefusal {
  const SilexgisRefusal({
    required this.entityUuid,
    required this.entityTable,
    required this.result,
    this.serverRow,
    SilexgisAction? action,
  }) : _action = action;

  final Uuid entityUuid;
  final String entityTable;
  final SyncRowResult result;
  final SilexgisAction? _action;

  /// The server's own version of a row that lost a conflict.
  ///
  /// **Null on a row whose position this account may not have** — the same
  /// answer the download gives, absence rather than a blurred stand-in. It
  /// means "re-read this row", not "something went wrong".
  final SyncFeatureRow? serverRow;

  /// What moves the row forward: the answer's own action, unless this device
  /// has kept the row back from sending, where only the caver's edit or
  /// decision can.
  SilexgisAction get action => _action ?? result.action;
  bool get isConflict => result.status == SyncRowStatus.conflict;

  /// True when the row lost a conflict and the server did not echo it back.
  /// A full read is what resolves it.
  bool get needsReread => isConflict && serverRow == null;
}

/// What a whole write did.
class SilexgisUploadReport {
  const SilexgisUploadReport({
    required this.batches,
    required this.written,
    required this.refused,
    required this.refusals,
    required this.duplicates,
    required this.replayed,
    this.held = 0,
  });

  const SilexgisUploadReport.nothingToSend()
    : batches = 0,
      written = 0,
      refused = 0,
      refusals = const <SilexgisRefusal>[],
      duplicates = const <SyncDuplicateReport>[],
      replayed = 0,
      held = 0;

  final int batches;
  final int written;
  final int refused;
  final List<SilexgisRefusal> refusals;

  /// What was already on the server near a row this run **created**. Never a
  /// verdict: every row listed was written. Whether two are the same cave is
  /// the caver's decision, not the server's and not this client's.
  final List<SyncDuplicateReport> duplicates;

  /// Batches answered from a stored result rather than applied again — the
  /// answer to the first attempt was lost on the way back.
  final int replayed;

  /// Items this run's upload left waiting for a reviewer. Nothing of them was
  /// written.
  final int held;

  bool get isEmpty => batches == 0;
}

/// Says which of the rows about to be sent the caver keeps back, with what
/// hangs on them.
typedef SilexgisKeepBack = Future<Set<Uuid>> Function(List<PendingUploadRow>);

/// Sends what the builder chose, and applies what comes back.
class SilexgisUploadRunner {
  SilexgisUploadRunner({
    required SilexgisSyncApi api,
    required SilexgisUploadBuilder builder,
    required SilexgisLocalStateRepository localState,
    required SilexgisHeldRowRepository heldRows,
    required String profileUuid,
    List<SilexgisUploadPart> parts = const <SilexgisUploadPart>[],
    SilexgisKeepBack? keepBack,
  }) : _api = api,
       _builder = builder,
       _localState = localState,
       _heldRows = heldRows,
       _profileUuid = profileUuid,
       _parts = parts,
       _keepBack = keepBack;

  final SilexgisSyncApi _api;
  final SilexgisUploadBuilder _builder;
  final SilexgisLocalStateRepository _localState;
  final SilexgisHeldRowRepository _heldRows;
  final String _profileUuid;

  /// The sections beside the feature rows, each built and answered by its
  /// own part. Only the parts the installation serves this run are passed.
  final List<SilexgisUploadPart> _parts;
  final SilexgisKeepBack? _keepBack;
  final _log = AppLogger.of('SilexgisUploadRunner');

  Future<SilexgisUploadReport> run(
    String setId, {
    required SilexgisCapabilities capabilities,
  }) async {
    var batches = 0;
    var written = 0;
    var refused = 0;
    var replayed = 0;
    var held = 0;
    final refusals = <SilexgisRefusal>[];
    final duplicates = <SyncDuplicateReport>[];

    /// Counts one answered batch and stores its feature rows' verdicts.
    Future<void> take(
      SyncUploadResult result,
      List<PendingUploadRow> rows,
    ) async {
      batches++;
      if (result.replayed) replayed++;
      written += result.written;
      refused += result.refused;
      duplicates.addAll(result.duplicates);
      if (rows.isEmpty) return;
      held += result.rows.where((r) => r.status == SyncRowStatus.held).length;
      // A row to read again comes back through the set read now, whichever
      // set it went to.
      refusals.addAll(await _applyAnswers(setId, rows, result));
    }

    /// Stores what each part's section of [batch] was answered. [resent] is
    /// true for items going a second time — sent again in this run, or under
    /// the identifier an earlier run sent them with — which go no further.
    Future<Map<SyncUploadSection, List<SyncUploadItem>>> applyParts(
      SyncUploadBatch batch,
      SyncUploadResult result, {
      required bool resent,
    }) async {
      final again = <SyncUploadSection, List<SyncUploadItem>>{};
      for (final part in _parts) {
        final sent = batch.sections[part.section];
        if (sent == null) continue;
        final answers = await part.apply(
          sent,
          result.answersFor(part.section) ?? const <SyncRowResult>[],
          resent: resent,
        );
        held += answers.held;
        refusals.addAll(answers.refusals);
        if (answers.resend.isNotEmpty) {
          (again[part.section] ??= <SyncUploadItem>[]).addAll(answers.resend);
        }
      }
      return again;
    }

    // Uploads whose answer was lost go again first, under the identifier they
    // went with, and before anything is built: until their verdicts are
    // stored, the builder and the parts would take them for edits still to
    // send. Each goes to the set it went to, also when the caver has chosen
    // another since: only that set's installation knows the identifier, and
    // the revisions are the profile's whichever set they came by.
    final attemptSets = <String>{
      setId,
      ...await _localState.readUploadAttemptSets(_profileUuid),
    };
    for (final attemptSet in attemptSets) {
      for (final attempt in await _unanswered(attemptSet)) {
        final batch = attempt.batch(_restore(attempt));
        final SyncUploadResult result;
        try {
          result = await _send(attemptSet, batch, attempt);
        } on SilexgisProblemException catch (e) {
          if (_staysSendable(e)) rethrow;
          // Refused whole, so this request wrote nothing. Whatever of it is
          // still to send goes in this run's own batches.
          _log.info(
            'an unanswered upload was refused whole (${e.code}); its items go '
            'again as new',
          );
          continue;
        }
        await take(result, attempt.rows);
        await applyParts(batch, result, resent: true);
        await _localState.dropUploadAttempt(_profileUuid, attempt.batchId);
      }
    }

    final due = await _builder.build();
    final keptBack = await _keepBack?.call(due) ?? const <Uuid>{};
    final pending = [
      for (final row in due)
        if (!keptBack.contains(row.entityUuid)) row,
    ];
    final context = SilexgisUploadContext(
      keptBack: keptBack,
      rowsSent: <Uuid>{
        for (final row in pending)
          if (!row.isDelete) row.entityUuid,
      },
    );
    final items = <SyncUploadSection, List<Object>>{
      SyncUploadSection.rows: pending,
      for (final part in _parts) part.section: await part.build(context),
    };
    if (batches == 0 && items.values.every((i) => i.isEmpty)) {
      return const SilexgisUploadReport.nothingToSend();
    }

    Future<Map<SyncUploadSection, List<SyncUploadItem>>> send(
      Map<SyncUploadSection, List<Object>> items, {
      required bool resent,
    }) async {
      final again = <SyncUploadSection, List<SyncUploadItem>>{};
      // A batch above the installation's ceiling is refused whole, before a
      // single item is looked at, so the split happens here rather than being
      // discovered from a refusal. Sections are taken in the server's apply
      // order, so an item never lands in an earlier batch than one it names.
      final chunks = chunkUploadSections<Object>(
        items,
        capabilities.uploadRowsMax,
      );
      for (final chunk in chunks) {
        final rows =
            chunk[SyncUploadSection.rows]?.cast<PendingUploadRow>() ??
            const <PendingUploadRow>[];
        // Each part is its own attempt and gets its own identifier: a batch
        // identifier stands for one attempt, and reusing one for different
        // items would have the server answer with the wrong stored result.
        final batch = SyncUploadBatch(
          batchId: Uuid.v7().toString(),
          clientFeatures: SilexgisContract.clientFeatures,
          rows: rows.map((p) => p.row).toList(growable: false),
          sections: <SyncUploadSection, List<SyncUploadItem>>{
            for (final part in _parts)
              if (chunk[part.section] case final sent?)
                part.section: sent.cast<SyncUploadItem>(),
          },
        );
        final attempt = SilexgisUploadInFlight(
          batchId: batch.batchId,
          clientFeatures: batch.clientFeatures,
          rows: rows,
          sections: <SyncUploadSection, SilexgisKeptSection>{
            for (final part in _parts)
              if (batch.sections[part.section] case final sent?)
                part.section: SilexgisKeptSection(
                  items: <Map<String, Object?>>[
                    for (final item in sent) item.toJson(),
                  ],
                  kept: part.keep(sent),
                ),
          },
        );
        await _localState.writeUploadAttempt(
          _profileUuid,
          setId,
          batchId: attempt.batchId,
          attempt: attempt.toJson(),
        );
        final result = await _send(setId, batch, attempt);
        await take(result, rows);
        for (final MapEntry(:key, :value) in (await applyParts(
          batch,
          result,
          resent: resent,
        )).entries) {
          (again[key] ??= <SyncUploadItem>[]).addAll(value);
        }
        // Only once every section's answers are stored: until then, the next
        // run asks for them again under this identifier.
        await _localState.dropUploadAttempt(_profileUuid, attempt.batchId);
      }
      return again;
    }

    final again = await send(items, resent: false);
    // An item answered with what to change goes once more, changed, in this
    // run. Once: a second refusal is reported rather than looped on.
    if (again.isNotEmpty) await send(again, resent: true);

    return SilexgisUploadReport(
      batches: batches,
      written: written,
      refused: refused,
      refusals: refusals,
      duplicates: duplicates,
      replayed: replayed,
      held: held,
    );
  }

  /// The uploads to [setId] sent on an earlier run whose answer never came.
  ///
  /// One this build cannot read — written by another version, say — is
  /// dropped rather than failing every run at this point: its rows then go
  /// again under a new identifier, as they did before attempts were kept.
  Future<List<SilexgisUploadInFlight>> _unanswered(String setId) async {
    final attempts = <SilexgisUploadInFlight>[];
    for (final json in await _localState.readUploadAttempts(
      _profileUuid,
      setId,
    )) {
      try {
        attempts.add(SilexgisUploadInFlight.fromJson(json));
      } on FormatException catch (e) {
        _log.warning('dropping a stored upload this build cannot read: $e');
        final batchId = json['batchId'];
        if (batchId is String) {
          await _localState.dropUploadAttempt(_profileUuid, batchId);
        }
      }
    }
    return attempts;
  }

  /// The sections of [attempt] whose parts run this time, as they read them
  /// back. One a part cannot read is left out, as one whose part does not run
  /// is: its items go again in this run's own batches.
  Map<SyncUploadSection, List<SyncUploadItem>> _restore(
    SilexgisUploadInFlight attempt,
  ) {
    final restored = <SyncUploadSection, List<SyncUploadItem>>{};
    for (final part in _parts) {
      final kept = attempt.sections[part.section];
      if (kept == null) continue;
      try {
        restored[part.section] = part.restore(kept.items, kept.kept);
      } on FormatException catch (e) {
        _log.warning(
          'leaving out a stored ${part.section.wireName} section this build '
          'cannot read: $e',
        );
      }
    }
    return restored;
  }

  /// Sends [batch], keeping [attempt] for as long as the batch may yet be
  /// applied.
  ///
  /// A refusal of the whole batch that nothing can retry is the one answer
  /// saying it never will be: nothing was written, and sending it again
  /// cannot change that. Every other failure — an answer lost on the way, a
  /// busy server, a lapsed sign-in, the same identifier still being applied —
  /// leaves the attempt for the next run to send again.
  Future<SyncUploadResult> _send(
    String setId,
    SyncUploadBatch batch,
    SilexgisUploadInFlight attempt,
  ) async {
    try {
      return await _api.upload(setId, batch);
    } on SilexgisProblemException catch (e) {
      if (!_staysSendable(e)) {
        await _localState.dropUploadAttempt(_profileUuid, attempt.batchId);
      }
      rethrow;
    }
  }

  /// Refusals of a feature row that ask for something this client cannot do
  /// for it: a human to tell two rows apart under one identifier, an
  /// administrator to add a kind, or a container or a shape that only the
  /// caver's edit can change. `sync.set_unbound` is not among them: it is
  /// mended on the selection, and the same row then goes as it is.
  static const Set<String> _cannotMend = <String>{
    SilexgisCodes.idConflict,
    SilexgisCodes.typeUnknown,
    SilexgisCodes.parentNotFound,
    SilexgisCodes.parentRequired,
    SilexgisCodes.geometryInvalid,
  };

  static bool _staysSendable(SilexgisProblemException e) =>
      e.action == SilexgisAction.retry || e.action == SilexgisAction.reAuth;

  /// Stores each row's verdict.
  ///
  /// A verdict rides a `200` and is per row: a device that edited forty caves
  /// offline and lost one to a conflict keeps the other thirty-nine.
  Future<List<SilexgisRefusal>> _applyAnswers(
    String setId,
    List<PendingUploadRow> sent,
    SyncUploadResult result,
  ) async {
    final byId = <String, PendingUploadRow>{
      for (final row in sent) row.row.id: row,
    };
    final revisions = <SilexgisRevisionEntry>[];
    final forgotten = <Uuid>[];
    final refusals = <SilexgisRefusal>[];
    final heldNow = <SilexgisHeldEntry>[];
    final conflicts = <SilexgisConflictEntry>[];
    final refusedNow = <SilexgisRefusedEntry>[];
    final removedThere = <PendingUploadRow>[];
    var readAgain = false;
    // Any other answer is the row's news now, whatever an earlier review said.
    final answeredOtherwise = <Uuid>[];

    for (final answer in result.rows) {
      final sentRow = byId[answer.id];
      if (sentRow == null) {
        _log.warning(
          'the answer names a row this batch did not send: '
          '${answer.id}',
        );
        continue;
      }

      if (answer.status != SyncRowStatus.held) {
        answeredOtherwise.add(sentRow.entityUuid);
      }
      switch (answer.status) {
        case SyncRowStatus.unchanged when sentRow.isDelete:
          // Already gone there, or never received: gone on both sides, as
          // after `deleted`.
          forgotten.add(sentRow.entityUuid);
        case SyncRowStatus.created:
        case SyncRowStatus.updated:
        case SyncRowStatus.unchanged:
          final revision = answer.revision;
          if (revision != null) {
            revisions.add(
              SilexgisRevisionEntry(
                entityUuid: sentRow.entityUuid,
                entityTable: sentRow.entityTable,
                wireKind: sentRow.row.kind.wireName,
                localUpdatedAt: sentRow.localUpdatedAt,
                revision: revision,
              ),
            );
          }
        case SyncRowStatus.deleted:
          // The row is gone there and gone here. Dropping the revision is what
          // stops the same tombstone going up again for ever, and makes the
          // identifier new to this installation if the caver recreates it.
          forgotten.add(sentRow.entityUuid);
        case SyncRowStatus.held:
          // Nothing was written, so the revision stays what it was and the
          // local edit stays unsent. What is recorded is the stamp it was sent
          // at, so it is not sent again until the caver edits it.
          final reviewId = answer.reviewId;
          if (reviewId == null) {
            _log.warning('a held answer named no review: ${answer.id}');
            break;
          }
          heldNow.add(
            SilexgisHeldEntry(
              section: SyncUploadSection.rows,
              entityUuid: sentRow.entityUuid,
              entityTable: sentRow.entityTable,
              wireKind: sentRow.row.kind.wireName,
              reviewId: reviewId,
              isDelete: sentRow.isDelete,
              sentLocalUpdatedAt: sentRow.localUpdatedAt,
            ),
          );
        case SyncRowStatus.conflict:
          // Kept for the caver to settle: until they do, the row is not sent
          // again, since it would only meet the same later version.
          conflicts.add(
            SilexgisConflictEntry(
              section: SyncUploadSection.rows,
              entityUuid: sentRow.entityUuid,
              entityTable: sentRow.entityTable,
              wireKind: sentRow.row.kind.wireName,
              code: answer.code ?? SilexgisCodes.conflict,
              isDelete: sentRow.isDelete,
              sentLocalUpdatedAt: sentRow.localUpdatedAt,
              current: result.conflictEchoFor(answer.id),
            ),
          );
          refusals.add(
            SilexgisRefusal(
              entityUuid: sentRow.entityUuid,
              entityTable: sentRow.entityTable,
              result: answer,
              serverRow: result.conflictFor(answer.id),
            ),
          );
        case SyncRowStatus.rejected
            when sentRow.isDelete &&
                (answer.code == SilexgisCodes.rowNotFound ||
                    answer.code == SilexgisCodes.rowDeleted):
          // The removal has nothing left to remove there: gone on both sides.
          forgotten.add(sentRow.entityUuid);
        case SyncRowStatus.rejected
            when answer.code == SilexgisCodes.rowNotFound:
          // The server never had the row after all, or no longer has any
          // record of it: forgotten, it goes as a new row next time.
          forgotten.add(sentRow.entityUuid);
          refusals.add(_refusal(sentRow, answer, result));
        case SyncRowStatus.rejected
            when answer.code == SilexgisCodes.rowDeleted:
          // Removed there while this device held an edit of it, exactly as a
          // tombstone over unsent work: kept here, and put to the caver, who
          // alone may send it again as a new row.
          removedThere.add(sentRow);
          refusals.add(_refusal(sentRow, answer, result));
        case SyncRowStatus.rejected
            when sentRow.isDelete && answer.action == SilexgisAction.stop:
          // A removal this account may not make: the server's row stands.
          // Forgotten, the removal stops; the read that follows starts from
          // the beginning, because only that brings back a row that did not
          // change there.
          forgotten.add(sentRow.entityUuid);
          readAgain = true;
          refusals.add(_refusal(sentRow, answer, result));
        case SyncRowStatus.rejected
            when answer.action == SilexgisAction.stop ||
                _cannotMend.contains(answer.code):
          // Sent again as it is, it can only be refused again: kept for the
          // caver, and not sent until they edit it.
          refusedNow.add(
            SilexgisRefusedEntry(
              section: SyncUploadSection.rows,
              entityUuid: sentRow.entityUuid,
              entityTable: sentRow.entityTable,
              wireKind: sentRow.row.kind.wireName,
              code: answer.code ?? '',
              isDelete: sentRow.isDelete,
              sentLocalUpdatedAt: sentRow.localUpdatedAt,
            ),
          );
          refusals.add(
            _refusal(
              sentRow,
              answer,
              result,
              // Not sent on the next sync after all, whatever the answer
              // asked of a client that could mend it.
              action: answer.action == SilexgisAction.applyAndResubmit
                  ? SilexgisAction.stop
                  : null,
            ),
          );
        case SyncRowStatus.rejected:
        case null:
          refusals.add(_refusal(sentRow, answer, result));
      }
    }

    await _localState.writeRevisions(_profileUuid, revisions);
    await _localState.forgetRevisions(_profileUuid, forgotten);
    await _heldRows.clear(
      _profileUuid,
      SyncUploadSection.rows,
      answeredOtherwise,
    );
    await _heldRows.recordHeld(_profileUuid, heldNow);
    await _heldRows.recordConflicts(_profileUuid, conflicts);
    await _heldRows.recordRefused(_profileUuid, refusedNow);
    for (final row in removedThere) {
      await _heldRows.recordDeletedOnServer(
        _profileUuid,
        row.entityUuid,
        entityTable: row.entityTable,
        wireKind: row.row.kind.wireName,
        localUpdatedAt: row.localUpdatedAt,
      );
    }
    await _localState.forgetRevisions(_profileUuid, <Uuid>[
      for (final row in removedThere) row.entityUuid,
    ]);
    if (readAgain) await _localState.dropCursor(_profileUuid, setId);
    return refusals;
  }

  static SilexgisRefusal _refusal(
    PendingUploadRow sentRow,
    SyncRowResult answer,
    SyncUploadResult result, {
    SilexgisAction? action,
  }) => SilexgisRefusal(
    entityUuid: sentRow.entityUuid,
    entityTable: sentRow.entityTable,
    result: answer,
    serverRow: result.conflictFor(answer.id),
    action: action,
  );
}
