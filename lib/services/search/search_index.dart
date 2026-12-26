import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:speleoloc/services/search/search_models.dart';
import 'package:speleoloc/services/search/search_query.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/uuid.dart';

/// How reading a document's text ended.
enum DocumentTextOutcome {
  /// Its text is in the index.
  read,

  /// It opened, but holds no text: a scan, most often.
  empty,

  /// It cannot be read: damaged, or locked with a password.
  unreadable,
}

/// What the index knows about one document's file.
class DocumentTextState {
  const DocumentTextState({
    required this.signature,
    required this.attempts,
    required this.outcome,
  });

  /// Identifies the file's content the state is about.
  final String signature;

  /// How many times reading was started without coming to an end.
  final int attempts;

  /// Null while reading has not come to an end.
  final DocumentTextOutcome? outcome;
}

/// The full-text index behind search, in a database file of its own.
///
/// It holds only copies of what the app's database and document files say,
/// so it is kept out of that database: exports and syncs do not carry it,
/// and it can be deleted at any time and built again.
class SearchIndex {
  SearchIndex(this._openExecutor);

  /// An index in the file [resolveFile] names, worked on by a background
  /// isolate. A file that cannot be opened is deleted and started afresh.
  factory SearchIndex.inFile(Future<File> Function() resolveFile) =>
      SearchIndex((afresh) async {
        final file = await resolveFile();
        if (afresh) {
          for (final suffix in const ['', '-wal', '-shm', '-journal']) {
            final part = File('${file.path}$suffix');
            if (await part.exists()) await part.delete();
          }
        }
        await file.parent.create(recursive: true);
        return NativeDatabase.createInBackground(file);
      });

  final Future<QueryExecutor> Function(bool afresh) _openExecutor;
  final _log = AppLogger.of('SearchIndex');
  Future<_IndexDatabase>? _opening;

  Future<_IndexDatabase> get _db => _opening ??= _open();

  Future<_IndexDatabase> _open() async {
    try {
      return await _tryOpen(afresh: false);
    } on Exception catch (e, st) {
      _log.warning('the search index did not open; starting afresh', e, st);
    }
    try {
      return await _tryOpen(afresh: true);
    } catch (_) {
      // The next use tries again.
      _opening = null;
      rethrow;
    }
  }

  Future<_IndexDatabase> _tryOpen({required bool afresh}) async {
    final db = _IndexDatabase(await _openExecutor(afresh));
    try {
      // A damaged file can open and only fail once a table is read.
      await db.customSelect('SELECT count(*) FROM record_fts').get();
      await db.customSelect('SELECT count(*) FROM page_fts').get();
      return db;
    } catch (_) {
      await db.close();
      rethrow;
    }
  }

  Future<void> close() async {
    final opening = _opening;
    _opening = null;
    if (opening != null) await (await opening).close();
  }

  /// Replaces every record in the index with [records].
  Future<void> replaceRecords(List<SearchRecord> records) async {
    final db = await _db;
    await db.transaction(() async {
      await db.customStatement('DELETE FROM record');
      await db.customStatement('DELETE FROM record_fts');
      await db.batch((batch) {
        for (final (i, r) in records.indexed) {
          batch
            ..customStatement(
              'INSERT INTO record (id, kind, uuid, cave_uuid) '
              'VALUES (?, ?, ?, ?)',
              [i + 1, r.kind.name, '${r.uuid}', r.caveUuid?.toString()],
            )
            ..customStatement(
              'INSERT INTO record_fts (rowid, title, codes, body, context) '
              'VALUES (?, ?, ?, ?, ?)',
              [
                i + 1,
                MarkedText.strip(r.title),
                r.codes,
                MarkedText.strip(r.body),
                MarkedText.strip(r.context),
              ],
            );
        }
      });
    });
  }

  /// What is known about each document's text, by document.
  Future<Map<Uuid, DocumentTextState>> documentStates() async {
    final rows = await (await _db)
        .customSelect('SELECT * FROM document_text')
        .get();
    return {
      for (final row in rows)
        Uuid.parse(row.read<String>('uuid')): DocumentTextState(
          signature: row.read('signature'),
          attempts: row.read('attempts'),
          outcome: DocumentTextOutcome.values
              .asNameMap()[row.readNullable<String>('outcome')],
        ),
    };
  }

  /// Notes that reading [uuid] starts, before anything opens the file: a
  /// file that takes the app down with it is then known by its attempts.
  Future<void> beginDocument(Uuid uuid, String signature, int attempts) async {
    final db = await _db;
    await db.transaction(() async {
      await _forget(db, uuid);
      await db.customStatement(
        'INSERT INTO document_text (uuid, signature, attempts) '
        'VALUES (?, ?, ?)',
        ['$uuid', signature, attempts],
      );
    });
  }

  /// Stores how reading [uuid] ended. [pages] is its text, page by page, or
  /// one entry for a document without pages.
  Future<void> finishDocument(
    Uuid uuid,
    DocumentTextOutcome outcome, {
    List<String> pages = const [],
    bool paged = false,
  }) async {
    final db = await _db;
    await db.transaction(() async {
      for (final (i, text) in pages.indexed) {
        if (text.trim().isEmpty) continue;
        final id = await db.customInsert(
          'INSERT INTO document_page (uuid, page) VALUES (?, ?)',
          variables: [Variable('$uuid'), Variable<int>(paged ? i + 1 : null)],
        );
        await db.customStatement(
          'INSERT INTO page_fts (rowid, text) VALUES (?, ?)',
          [id, MarkedText.strip(text)],
        );
      }
      await db.customStatement(
        'UPDATE document_text SET outcome = ? WHERE uuid = ?',
        [outcome.name, '$uuid'],
      );
    });
  }

  /// Drops everything known about the text of [uuids].
  Future<void> forgetDocuments(Iterable<Uuid> uuids) async {
    final db = await _db;
    await db.transaction(() async {
      for (final uuid in uuids) {
        await _forget(db, uuid);
      }
    });
  }

  Future<void> _forget(_IndexDatabase db, Uuid uuid) async {
    await db.customStatement(
      'DELETE FROM page_fts WHERE rowid IN '
      '(SELECT id FROM document_page WHERE uuid = ?)',
      ['$uuid'],
    );
    await db.customStatement('DELETE FROM document_page WHERE uuid = ?', [
      '$uuid',
    ]);
    await db.customStatement('DELETE FROM document_text WHERE uuid = ?', [
      '$uuid',
    ]);
  }

  /// The best [limit] results of each kind that has any.
  Future<List<SearchGroup>> search(SearchQuery query, {int limit = 50}) async {
    final db = await _db;
    final groups = <SearchGroup>[];
    for (final kind in SearchKind.values) {
      // One more than shown tells whether the list was cut.
      var hits = await _recordHits(db, query, kind, limit + 1);
      if (kind == SearchKind.document) {
        hits = _merge(hits, await _pageHits(db, query));
      }
      if (hits.isEmpty) continue;
      groups.add(
        SearchGroup(
          kind: kind,
          hits: hits.take(limit).toList(),
          truncated: hits.length > limit,
        ),
      );
    }
    return groups;
  }

  Future<List<SearchHit>> _recordHits(
    _IndexDatabase db,
    SearchQuery query,
    SearchKind kind,
    int limit,
  ) async {
    final rows = await db
        .customSelect(
          'SELECT r.uuid, r.cave_uuid, record_fts.context AS context, '
          'highlight(record_fts, 0, ?1, ?2) AS title, '
          "snippet(record_fts, 2, ?1, ?2, '…', 16) AS snippet "
          'FROM record_fts JOIN record r ON r.id = record_fts.rowid '
          'WHERE record_fts MATCH ?3 AND r.kind = ?4 '
          // A name outweighs a code, and both a mention in a description.
          'ORDER BY bm25(record_fts, 10.0, 8.0, 1.0, 0.5), r.id LIMIT ?5',
          variables: [
            const Variable(MarkedText.start),
            const Variable(MarkedText.end),
            Variable(query.records),
            Variable(kind.name),
            Variable(limit),
          ],
        )
        .get();
    return [
      for (final row in rows)
        SearchHit(
          kind: kind,
          uuid: Uuid.parse(row.read<String>('uuid')),
          caveUuid: Uuid.tryParse(row.readNullable<String>('cave_uuid')),
          title: MarkedText.parse(row.read('title')),
          context: row.read('context'),
          snippet: _matching(row.read('snippet')),
        ),
    ];
  }

  MarkedText? _matching(String snippet) {
    final marked = MarkedText.parse(snippet.replaceAll(RegExp(r'\s+'), ' '));
    return marked.hasMatch ? marked : null;
  }

  /// How many matching pages are looked at. Past this, a word is so common
  /// that further documents would not help.
  static const _pageLimit = 500;

  Future<List<SearchHit>> _pageHits(
    _IndexDatabase db,
    SearchQuery query,
  ) async {
    final rows = await db
        .customSelect(
          'SELECT p.uuid, p.page, r.cave_uuid, '
          't.title AS title, t.context AS context, '
          "snippet(page_fts, 0, ?1, ?2, '…', 16) AS snippet "
          'FROM page_fts '
          'JOIN document_page p ON p.id = page_fts.rowid '
          // A page of a document the records do not name is not shown.
          "JOIN record r ON r.uuid = p.uuid AND r.kind = 'document' "
          'JOIN record_fts t ON t.rowid = r.id '
          'WHERE page_fts MATCH ?3 ORDER BY page_fts.rank LIMIT $_pageLimit',
          variables: [
            const Variable(MarkedText.start),
            const Variable(MarkedText.end),
            Variable(query.pages),
          ],
        )
        .get();
    final pageCounts = <String, int>{};
    for (final row in rows) {
      pageCounts.update(
        row.read<String>('uuid'),
        (n) => n + 1,
        ifAbsent: () => 1,
      );
    }
    final seen = <String>{};
    return [
      for (final row in rows)
        if (seen.add(row.read<String>('uuid')))
          SearchHit(
            kind: SearchKind.document,
            uuid: Uuid.parse(row.read<String>('uuid')),
            caveUuid: Uuid.tryParse(row.readNullable<String>('cave_uuid')),
            title: MarkedText([(text: row.read('title'), match: false)]),
            context: row.read('context'),
            snippet: _matching(row.read('snippet')),
            page: row.readNullable('page'),
            pageCount: pageCounts[row.read<String>('uuid')]!,
          ),
    ];
  }

  /// Documents whose title or description matches come first, with the page
  /// that matches when their text does too.
  List<SearchHit> _merge(List<SearchHit> records, List<SearchHit> pages) {
    final byUuid = {for (final hit in pages) hit.uuid: hit};
    return [
      for (final hit in records)
        if (byUuid.remove(hit.uuid) case final text?)
          hit.withText(text)
        else
          hit,
      ...byUuid.values,
    ];
  }
}

/// The index file. It has no upgrade path: another version's tables are
/// dropped and filled again.
class _IndexDatabase extends GeneratedDatabase {
  _IndexDatabase(super.executor);

  @override
  int get schemaVersion => 1;

  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];

  static const _tokenizer = "tokenize = 'unicode61 remove_diacritics 2'";

  static const _tables = {
    'record':
        'CREATE TABLE record (id INTEGER PRIMARY KEY, kind TEXT NOT NULL, '
        'uuid TEXT NOT NULL, cave_uuid TEXT)',
    'record_fts':
        'CREATE VIRTUAL TABLE record_fts USING '
        'fts5(title, codes, body, context, $_tokenizer)',
    'document_text':
        'CREATE TABLE document_text (uuid TEXT PRIMARY KEY, '
        'signature TEXT NOT NULL, attempts INTEGER NOT NULL, outcome TEXT)',
    'document_page':
        'CREATE TABLE document_page (id INTEGER PRIMARY KEY, '
        'uuid TEXT NOT NULL, page INTEGER)',
    'page_fts': 'CREATE VIRTUAL TABLE page_fts USING fts5(text, $_tokenizer)',
  };

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) => _createTables(),
    onUpgrade: (_, _, _) => _createTables(),
  );

  Future<void> _createTables() async {
    for (final MapEntry(key: name, value: sql) in _tables.entries) {
      await customStatement('DROP TABLE IF EXISTS $name');
      await customStatement(sql);
    }
    await customStatement('CREATE INDEX record_uuid ON record(uuid)');
    await customStatement(
      'CREATE INDEX document_page_uuid ON document_page(uuid)',
    );
  }
}
