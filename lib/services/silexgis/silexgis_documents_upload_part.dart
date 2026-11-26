import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/silexgis/model/silexgis_problem.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_documents.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_result.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_file_store.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_row_composer.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_upload_planner.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_upload_run.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_sending_gate.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_stager.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_document_updater.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_row_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_kept_plan.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_server_link_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_staged_upload_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_upload_part.dart';
import 'package:speleoloc/services/silexgis/silexgis_upload_runner.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/contained_path.dart';
import 'package:speleoloc/utils/file_digest.dart';

/// The `documents` section: documentation files new to the installation,
/// edited here, or removed here.
///
/// A row that brings new content has its bytes staged first, and goes up only
/// once they wait on the server under the hash the row states. Whether bytes
/// may go at all in this run is the gate's to say; when they may not, the
/// documents that need them wait, and every row that needs none still goes.
class SilexgisDocumentsUploadPart implements SilexgisUploadPart {
  SilexgisDocumentsUploadPart({
    required SilexgisDocumentUploadPlanner planner,
    required SilexgisDocumentUploadRun run,
    required SilexgisFileStager stager,
    required SilexgisFileSendingGate gate,
    required SilexgisStagedUploadRepository staged,
    required SilexgisLocalStateRepository localState,
    required SilexgisHeldRowRepository heldRows,
    required SilexgisServerLinkRepository serverLinks,
    required Future<Directory> Function() baseDir,
    required String profileUuid,
    SilexgisDocumentRowComposer composer = const SilexgisDocumentRowComposer(),
  }) : _planner = planner,
       _run = run,
       _stager = stager,
       _gate = gate,
       _staged = staged,
       _localState = localState,
       _heldRows = heldRows,
       _serverLinks = serverLinks,
       _baseDir = baseDir,
       _profileUuid = profileUuid,
       _composer = composer;

  final SilexgisDocumentUploadPlanner _planner;
  final SilexgisDocumentUploadRun _run;
  final SilexgisFileStager _stager;
  final SilexgisFileSendingGate _gate;
  final SilexgisStagedUploadRepository _staged;
  final SilexgisLocalStateRepository _localState;
  final SilexgisHeldRowRepository _heldRows;
  final SilexgisServerLinkRepository _serverLinks;
  final Future<Directory> Function() _baseDir;
  final String _profileUuid;
  final SilexgisDocumentRowComposer _composer;
  final _log = AppLogger.of('SilexgisDocumentsUploadPart');

  /// The document each row sent stands for, and the local row's stamp as
  /// sent, by row identifier.
  final Map<String, _SentDocument> _sent = <String, _SentDocument>{};

  /// What was staged, per document sent this run.
  final Map<String, SilexgisStageRequest> _requests =
      <String, SilexgisStageRequest>{};

  static const String entityTable = SilexgisHeldDocumentUpdater.entityTable;
  static const String wireKind = SilexgisHeldDocumentUpdater.wireKind;

  @override
  SyncUploadSection get section => SyncUploadSection.documents;

  /// Where the bytes of a document whose row names [fileName] live, or null
  /// when the name points anywhere but the documentation folder. Rows also
  /// arrive from other devices, and one naming the database or a parent
  /// folder must not get that file sent as a document.
  static String? _documentPath(Directory base, String fileName) {
    final path = containedPath(base.path, fileName);
    if (path == null) return null;
    final folder = p.join(base.path, SilexgisDocumentFileStore.storageSubDir);
    return p.isWithin(folder, path) ? path : null;
  }

  @override
  Future<List<SyncUploadItem>> build(SilexgisUploadContext context) async {
    await _stager.withdrawAbandoned();
    final plan = _run.plan = await _planner.plan(context);

    var missing = 0;
    var notMatching = 0;
    final candidates = <(SilexgisPlannedDocument, File, int)>[];
    Directory? base;
    for (final document in plan.documents.where((d) => d.sendsBytes)) {
      base ??= await _baseDir();
      final path = _documentPath(base, document.row!.fileName);
      if (path == null) {
        _log.warning('a file to send is named outside the documents folder');
        missing++;
        _run.keptBack.add(document.id);
        continue;
      }
      final file = File(path);
      if (!await file.exists()) {
        _log.warning('a file to send is no longer on this device');
        missing++;
        _run.keptBack.add(document.id);
        continue;
      }
      candidates.add((document, file, await file.length()));
    }

    // Asked on the files' sizes, before any is read: hashing a video that
    // then waits for Wi-Fi costs seconds of work, and keeps the caver waiting
    // for the question.
    var waiting = 0;
    if (candidates.isNotEmpty &&
        !await _gate.mayFilesGo(
          files: candidates.length,
          bytes: candidates.fold(0, (sum, c) => sum + c.$3),
        )) {
      waiting = candidates.length;
      for (final (document, _, _) in candidates) {
        _run.keptBack.add(document.id);
      }
      candidates.clear();
    }

    final needBytes = <SilexgisPlannedDocument>[];
    for (final (document, file, _) in candidates) {
      final digest = await FileDigest.of(file.path);
      final recorded = document.row!.fileHash?.toLowerCase();
      if (recorded != null &&
          recorded.isNotEmpty &&
          recorded != digest.sha256Hex) {
        _log.warning(
          'a file to send is not the one its row records; it is not sent',
        );
        notMatching++;
        _run.keptBack.add(document.id);
        continue;
      }
      needBytes.add(document);
      _requests[document.id.toString()] = SilexgisStageRequest(
        documentUuid: document.id,
        file: file,
        fileName: SilexgisDocumentRowComposer.fileNameOf(
          document.row!.fileName,
        ),
        sha256: digest.sha256Hex,
        sizeBytes: digest.size,
      );
    }

    var stagedCount = 0;
    var quota = 0;
    var tooLarge = 0;
    var typeRefused = 0;
    var failed = 0;
    final contents = <Uuid, SilexgisStagedContent>{};
    for (final document in needBytes) {
      final request = _requests[document.id.toString()]!;
      final result = await _stager.stage(request);
      switch (result.outcome) {
        case SilexgisStageOutcome.staged:
          stagedCount++;
          contents[document.id] = SilexgisStagedContent(
            transferId: result.transferId!,
            sha256: request.sha256,
            sizeBytes: request.sizeBytes,
          );
          continue;
        case SilexgisStageOutcome.quotaExceeded:
          quota++;
        case SilexgisStageOutcome.tooLarge:
          tooLarge++;
        case SilexgisStageOutcome.typeRefused:
          typeRefused++;
        case SilexgisStageOutcome.forbidden:
        case SilexgisStageOutcome.hashMismatch:
        case SilexgisStageOutcome.interrupted:
          failed++;
      }
      _run.keptBack.add(document.id);
    }
    _run.files = SilexgisFilesReport(
      staged: stagedCount,
      waitingForNetwork: waiting,
      quotaExceeded: quota,
      tooLarge: tooLarge,
      typeRefused: typeRefused,
      missing: missing,
      notMatching: notMatching,
      failed: failed,
    );

    final items = <SyncUploadItem>[];
    for (final document in plan.documents) {
      if (_run.keptBack.contains(document.id)) continue;
      final row = _composer.compose(document, content: contents[document.id]);
      if (row == null) {
        _run.keptBack.add(document.id);
        continue;
      }
      _sent[row.id] = _SentDocument(document.id, document.row?.updatedAt);
      // Named as its author, so the people part describes them in this run.
      if (row.createdByDeviceUserId != null) {
        if (document.row?.createdByUserUuid case final author?) {
          context.authors.add(author);
        }
      }
      items.add(row);
    }
    return items;
  }

  @override
  Future<SilexgisPartAnswers> apply(
    List<SyncUploadItem> sent,
    List<SyncRowResult> answers, {
    required bool resent,
  }) async {
    final byId = <String, SyncUploadDocument>{
      for (final item in sent.whereType<SyncUploadDocument>()) item.id: item,
    };
    final revisions = <SilexgisRevisionEntry>[];
    final forgotten = <Uuid>[];
    final linksGone = <Uuid>[];
    final heldNow = <SilexgisHeldEntry>[];
    final conflicts = <SilexgisConflictEntry>[];
    final answeredOtherwise = <Uuid>[];
    final refusals = <SilexgisRefusal>[];
    final resend = <SyncUploadItem>[];
    var held = 0;

    for (final answer in answers) {
      final item = byId[answer.id];
      final document = _sent[answer.id];
      if (item == null || document == null) {
        _log.warning('the answer names a document this batch did not send');
        continue;
      }
      final stamp = document.stamp;
      if (answer.status != SyncRowStatus.held) {
        answeredOtherwise.add(document.id);
      }

      switch (answer.status) {
        case SyncRowStatus.created:
        case SyncRowStatus.updated:
        case SyncRowStatus.unchanged:
          if (item.deleted) {
            forgotten.add(document.id);
            break;
          }
          if (answer.revision case final revision?) {
            revisions.add(
              SilexgisRevisionEntry(
                entityUuid: document.id,
                entityTable: entityTable,
                wireKind: wireKind,
                revision: revision,
                localUpdatedAt: stamp,
              ),
            );
          }
          if (item.stagedUploadId case final transferId?) {
            await _staged.markAdopted(_profileUuid, document.id, transferId);
          }
        case SyncRowStatus.deleted:
          forgotten.add(document.id);
        case SyncRowStatus.held:
          held++;
          final reviewId = answer.reviewId;
          if (reviewId == null) {
            _log.warning('a held answer named no review: ${answer.id}');
            break;
          }
          // The staged bytes wait on the server with the proposal.
          heldNow.add(
            SilexgisHeldEntry(
              section: section,
              entityUuid: document.id,
              entityTable: entityTable,
              wireKind: wireKind,
              reviewId: reviewId,
              isDelete: item.deleted,
              sentLocalUpdatedAt: stamp,
            ),
          );
        case SyncRowStatus.rejected
            when !resent &&
                (answer.code == SilexgisCodes.fileBytesMissing ||
                    answer.code == SilexgisCodes.fileHashMismatch):
          final again = await _restage(item);
          if (again != null) {
            _run.resent.add(document.id);
            resend.add(again);
            break;
          }
          refusals.add(_refusal(document, answer));
        case SyncRowStatus.rejected
            when answer.code == SilexgisCodes.rowNotFound:
          // Not there after all: forgotten, it goes as a new document next
          // time, bytes and all — and with its links, which went there with
          // it.
          forgotten.add(document.id);
          linksGone.add(document.id);
          refusals.add(_refusal(document, answer));
        case SyncRowStatus.conflict:
          // Somebody wrote the document, or gave it new bytes, since: kept for
          // the caver to settle rather than sent against the same revision
          // again.
          conflicts.add(
            SilexgisConflictEntry(
              section: section,
              entityUuid: document.id,
              entityTable: entityTable,
              wireKind: wireKind,
              code: answer.code ?? SilexgisCodes.conflict,
              isDelete: item.deleted,
              sentLocalUpdatedAt: stamp,
            ),
          );
          refusals.add(_refusal(document, answer));
        case SyncRowStatus.rejected:
        case null:
          refusals.add(_refusal(document, answer));
      }
    }

    await _localState.writeRevisions(_profileUuid, revisions);
    await _localState.forgetRevisions(_profileUuid, forgotten);
    for (final id in forgotten) {
      await _staged.delete(_profileUuid, id);
    }
    for (final id in linksGone) {
      await _serverLinks.forgetDocument(_profileUuid, id);
    }
    await _heldRows.clear(_profileUuid, section, answeredOtherwise);
    await _heldRows.recordHeld(_profileUuid, heldNow);
    await _heldRows.recordConflicts(_profileUuid, conflicts);
    return SilexgisPartAnswers(refusals: refusals, resend: resend, held: held);
  }

  /// The row again, naming freshly staged bytes, or null when they could not
  /// be staged or the row brought none.
  Future<SyncUploadDocument?> _restage(SyncUploadDocument item) async {
    final request = _requests[item.id];
    if (request == null) return null;
    await _stager.forget(request.documentUuid);
    final result = await _stager.stage(request);
    if (!result.isStaged) return null;
    return item.withStagedUpload(result.transferId!);
  }

  SilexgisRefusal _refusal(_SentDocument document, SyncRowResult answer) =>
      SilexgisRefusal(
        entityUuid: document.id,
        entityTable: entityTable,
        result: answer,
      );

  @override
  Object? keep(List<SyncUploadItem> sent) => <Object?>[
    for (final item in sent)
      if (item is SyncUploadDocument && _sent[item.id] != null)
        _sent[item.id]!.toJson()
      else
        null,
  ];

  /// Read back, a document goes again exactly as it went: its staged bytes
  /// are not staged anew in that run.
  @override
  List<SyncUploadItem> restore(List<Map<String, Object?>> items, Object? kept) {
    if (kept is! List || kept.length != items.length) {
      throw const FormatException('not a kept documents section');
    }
    final documents = <SyncUploadItem>[];
    for (var i = 0; i < items.length; i++) {
      final document = SyncUploadDocument.fromJson(items[i]);
      if (kept[i] case final Map<Object?, Object?> sent) {
        _sent[document.id] = _SentDocument.fromJson(sent);
      }
      documents.add(document);
    }
    return documents;
  }
}

class _SentDocument {
  const _SentDocument(this.id, this.stamp);

  final Uuid id;

  /// The local row's stamp as sent; null for a removal.
  final int? stamp;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id.toString(),
    'stamp': stamp,
  };

  static _SentDocument fromJson(Map<Object?, Object?> json) =>
      _SentDocument(keptUuid(json['id']), keptInt(json['stamp']));
}
