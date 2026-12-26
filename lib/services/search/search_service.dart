import 'dart:async';
import 'dart:io';

import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/services/search/document_text_reader.dart';
import 'package:speleoloc/services/search/search_index.dart';
import 'package:speleoloc/services/search/search_models.dart';
import 'package:speleoloc/services/search/search_query.dart';
import 'package:speleoloc/services/search/search_record_source.dart';
import 'package:speleoloc/utils/app_logger.dart';

/// How far reading the documents' text has come.
class DocumentReadProgress {
  const DocumentReadProgress({
    required this.done,
    required this.total,
    required this.withoutText,
  });

  final int done;
  final int total;

  /// Documents of a searchable format whose text cannot be searched: scans,
  /// and files that are damaged or locked with a password.
  final int withoutText;

  bool get finished => done >= total;
}

/// Finds places, caves, areas, trips and documents by the words in them.
class SearchService {
  SearchService({
    required SearchRecordSource records,
    required IDocumentationRepository documents,
    required SearchIndex index,
    required DocumentTextReader reader,
    required Future<File?> Function(String fileName) resolveFile,
  }) : _records = records,
       _documents = documents,
       _index = index,
       _reader = reader,
       _resolveFile = resolveFile;

  final SearchRecordSource _records;
  final IDocumentationRepository _documents;
  final SearchIndex _index;
  final DocumentTextReader _reader;
  final Future<File?> Function(String fileName) _resolveFile;
  final _log = AppLogger.of('SearchService');

  /// A file whose reading was started this often and never ended is taken
  /// for one that brings the app down, and is not opened again.
  static const _maxAttempts = 2;

  Future<void> _lastRead = Future<void>.value();

  /// Brings names and descriptions in the index up to date.
  Future<void> refreshRecords() async =>
      _index.replaceRecords(await _records.readAll());

  /// The results for [text], grouped by kind; none when it has no word.
  Future<List<SearchGroup>> search(String text) async {
    final query = SearchQuery.parse(text);
    return query == null ? const [] : _index.search(query);
  }

  /// Reads the text of the documents that are new or have changed since the
  /// last time, one after another, and drops that of the documents gone.
  ///
  /// Cancelling the subscription stops it after the document at hand; the
  /// next call goes on from there.
  Stream<DocumentReadProgress> readDocuments() async* {
    final previous = _lastRead;
    final ended = Completer<void>();
    _lastRead = ended.future;
    try {
      await previous;
      yield* _readDocuments();
    } finally {
      ended.complete();
    }
  }

  Stream<DocumentReadProgress> _readDocuments() async* {
    final documents = [
      for (final doc in await _documents.getDocumentationFiles())
        if (doc.deletedAt == null && DocumentTextReader.canRead(doc.fileName))
          doc,
    ];
    final states = await _index.documentStates();
    final present = {for (final doc in documents) doc.uuid};
    await _index.forgetDocuments(
      states.keys.where((uuid) => !present.contains(uuid)),
    );

    var withoutText = 0;
    final pending = <(DocumentationFile, int)>[];
    for (final doc in documents) {
      final state = states[doc.uuid];
      final known = state != null && state.signature == _signature(doc);
      if (!known) {
        pending.add((doc, 1));
      } else if (state.outcome == null && state.attempts < _maxAttempts) {
        pending.add((doc, state.attempts + 1));
      } else if (state.outcome != DocumentTextOutcome.read) {
        withoutText++;
      }
    }

    var done = 0;
    DocumentReadProgress progress() => DocumentReadProgress(
      done: done,
      total: pending.length,
      withoutText: withoutText,
    );
    yield progress();
    for (final (doc, attempt) in pending) {
      final outcome = await _readDocument(doc, attempt);
      if (outcome != null && outcome != DocumentTextOutcome.read) {
        withoutText++;
      }
      done++;
      yield progress();
    }
  }

  /// Null when the document was not read for a reason that may pass, such as
  /// a file not downloaded yet.
  Future<DocumentTextOutcome?> _readDocument(
    DocumentationFile doc,
    int attempt,
  ) async {
    final file = await _resolveFile(doc.fileName);
    if (file == null) return null;
    await _index.beginDocument(doc.uuid, _signature(doc), attempt);
    try {
      final (:pages, :paged) = await _reader.read(file);
      final outcome = pages.any((text) => text.trim().isNotEmpty)
          ? DocumentTextOutcome.read
          : DocumentTextOutcome.empty;
      await _index.finishDocument(
        doc.uuid,
        outcome,
        pages: pages,
        paged: paged,
      );
      return outcome;
    } on UnreadableDocumentException catch (e) {
      _log.info('document ${doc.uuid} has no readable text: $e');
      const outcome = DocumentTextOutcome.unreadable;
      await _index.finishDocument(doc.uuid, outcome);
      return outcome;
    } on Exception catch (e, st) {
      _log.warning('reading the text of ${doc.uuid} failed', e, st);
      await _index.forgetDocuments([doc.uuid]);
      return null;
    }
  }

  String _signature(DocumentationFile doc) =>
      '${doc.fileSize}|${doc.fileHash}|${doc.fileName}';
}
