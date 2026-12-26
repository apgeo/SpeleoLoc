import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/documentation_repository.dart';
import 'package:speleoloc/services/search/document_text_reader.dart';
import 'package:speleoloc/services/search/pdf_text_reader.dart';
import 'package:speleoloc/services/search/search_index.dart';
import 'package:speleoloc/services/search/search_models.dart';
import 'package:speleoloc/services/search/search_record_source.dart';
import 'package:speleoloc/services/search/search_service.dart';

import '../../support/pdfium.dart';
import '../../support/pump_app.dart';
import '../../support/search_fixture.dart';

/// Search over records and over the text of documents. Every name and text
/// is invented.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(usePdfiumFromBuild);

  late Directory root;
  late AppDatabase db;
  late SearchFixture fixture;
  late SearchIndex index;
  late List<String> opened;
  late Future<List<String>> Function(File file) readPdf;

  SearchIndex openIndex() =>
      SearchIndex.inFile(() async => File(p.join(root.path, 'c', 'index.db')));

  SearchService service() => SearchService(
    records: SearchRecordSource(db),
    documents: DocumentationRepository(db, _NoLogger(), _NoUser()),
    index: index,
    reader: DocumentTextReader(
      readPdf: (file) {
        opened.add(p.basename(file.path));
        return readPdf(file);
      },
    ),
    resolveFile: (name) async {
      final file = File(p.join(fixture.docs.path, name));
      return file.existsSync() ? file : null;
    },
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('speleoloc_search_');
    mockPathProvider(documents: root, temporary: root);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    fixture = SearchFixture(
      db,
      await Directory(p.join(root.path, 'd')).create(),
    );
    index = openIndex();
    opened = [];
    readPdf = readPdfText;
  });

  tearDown(() async {
    await index.close();
    await db.close();
    await root.delete(recursive: true);
  });

  /// The titles found for [text], by kind.
  Future<Map<SearchKind, List<String>>> find(String text) async => {
    for (final group in await service().search(text))
      group.kind: [for (final hit in group.hits) hit.title.plain],
  };

  group('records', () {
    late Uuid cave;

    setUp(() async {
      final area = await fixture.surfaceArea('Munții Inventați');
      cave = await fixture.cave(
        'Peștera Exemplu',
        description: 'Long and wet',
        area: area,
      );
      await fixture.place(
        cave,
        'Sala Mare',
        description: 'Reached by the galeria activă',
        code: 'K-1204',
      );
      await fixture.place(cave, 'Sifonul Întâi', description: 'Sala de sus');
      final trip = await fixture.trip(cave, 'Spring visit', log: 'rope left');
      await fixture.note(trip, 'waterfall is loud');
      await service().refreshRecords();
    });

    test(
      'letter case and diacritics do not matter, old or new letters',
      () async {
        for (final text in ['pestera', 'PEȘTERA', 'peştera', 'pește']) {
          expect(await find(text), {
            SearchKind.cave: ['Peștera Exemplu'],
          }, reason: text);
        }
      },
    );

    test('a name counts for more than a mention', () async {
      expect(await find('sala'), {
        SearchKind.place: ['Sala Mare', 'Sifonul Întâi'],
      });
    });

    test('another ending of the word is found', () async {
      expect(await find('galerie'), {
        SearchKind.place: ['Sala Mare'],
      });
    });

    test('the cave narrows a search but does not list its places', () async {
      expect(await find('exemplu'), {
        SearchKind.cave: ['Peștera Exemplu'],
      });
      expect(await find('exemplu mare'), {
        SearchKind.place: ['Sala Mare'],
      });
      expect(await find('altceva mare'), isEmpty);
    });

    test(
      'a printed code, a surface area, a log and a note are found',
      () async {
        expect((await find('k-12'))[SearchKind.place], ['Sala Mare']);
        expect((await find('inventati'))[SearchKind.cave], ['Peștera Exemplu']);
        expect((await find('rope'))[SearchKind.trip], ['Spring visit']);
        expect((await find('waterfall'))[SearchKind.trip], ['Spring visit']);
      },
    );

    test('a hit says where it belongs and what matched', () async {
      final hit = (await service().search('activ')).single.hits.single;
      expect(hit.context, 'Peștera Exemplu');
      expect(hit.caveUuid, cave);
      expect(hit.title.hasMatch, isFalse);
      expect(hit.snippet!.pieces.where((p) => p.match).single.text, 'activă');
    });

    test('a refresh follows renames and deletions', () async {
      await (db.update(db.cavePlaces)
            ..where((t) => t.title.equals('Sala Mare')))
          .write(const CavePlacesCompanion(title: Value('Balconul')));
      await (db.update(
        db.caveTrips,
      )).write(const CaveTripsCompanion(deletedAt: Value(5)));
      await service().refreshRecords();
      expect(await find('balcon'), {
        SearchKind.place: ['Balconul'],
      });
      expect(await find('spring'), isEmpty);
    });

    test('typed query syntax finds nothing and does not fail', () async {
      for (final text in ['"', 'NOT', 'sala*) OR (', 'title:sala', '{', '^x']) {
        await service().search(text);
      }
    });
  });

  test('a long list is cut and says so', () async {
    final cave = await fixture.cave('Cave');
    for (var i = 0; i < 53; i++) {
      await fixture.place(cave, 'Station $i');
    }
    await service().refreshRecords();
    final group = (await service().search('station')).single;
    expect(group.hits, hasLength(50));
    expect(group.truncated, isTrue);
  });

  group('documents', () {
    test('the text of a PDF is found with its page', () async {
      final cave = await fixture.cave('Cave');
      final place = await fixture.place(cave, 'Hall');
      await fixture.document(
        'Survey report',
        'a.pdf',
        await fixture.pdf([
          'Introduction',
          'Peștera are un sifon adânc și o galerie fosilă',
          'Al doilea sifon',
        ]),
        place: place,
      );
      final s = service();
      await s.refreshRecords();
      final progress = await s.readDocuments().toList();
      expect(progress.first.total, 1);
      expect(progress.last.finished, isTrue);
      expect(progress.last.withoutText, 0);

      final hit = (await s.search('sifon adanc')).single.hits.single;
      expect(hit.title.plain, 'Survey report');
      expect(hit.page, 2);
      expect(hit.context, 'Cave · Hall');
      expect(hit.snippet!.plain, contains('sifon adânc'));
      expect((await s.search('sifon')).single.hits.single.pageCount, 2);
    });

    test('text, table and rich-text files are found, without a page', () async {
      await fixture.document('Note', 'n.txt', utf8.encode('dry stalactite'));
      // Windows-1250, as spreadsheets set to Romanian save it.
      await fixture.document('Table', 't.csv', [
        ...ascii.encode('pe'),
        0xBA,
        ...ascii.encode('tera;3\n'),
      ]);
      await fixture.document(
        'Rich',
        'r.qldoc',
        utf8.encode(
          jsonEncode([
            {'insert': 'Low '},
            {
              'insert': 'crawl',
              'attributes': {'bold': true},
            },
            {
              'insert': {'image': 'x'},
            },
          ]),
        ),
      );
      final s = service();
      await s.refreshRecords();
      await s.readDocuments().drain<void>();
      expect((await find('stalactite'))[SearchKind.document], ['Note']);
      expect((await find('peșteră'))[SearchKind.document], ['Table']);
      expect((await find('low crawl'))[SearchKind.document], ['Rich']);
      final hit = (await s.search('stalactite')).single.hits.single;
      expect(hit.page, isNull);
    });

    test('a document matching by title and text is listed once', () async {
      await fixture.document('Sump dive', 'n.txt', utf8.encode('the sump'));
      await fixture.document('Other', 'o.txt', utf8.encode('a sump too'));
      final s = service();
      await s.refreshRecords();
      await s.readDocuments().drain<void>();
      final hits = (await s.search('sump')).single.hits;
      expect(hits.map((h) => h.title.plain), ['Sump dive', 'Other']);
      expect(hits.first.snippet!.plain, 'the sump');
    });

    test('scans and damaged files are counted and not read again', () async {
      await fixture.document('Scan', 's.pdf', await fixture.pdf(['']));
      await fixture.document('Broken', 'b.pdf', utf8.encode('not a PDF'));
      final last = await service().readDocuments().last;
      expect(last.withoutText, 2);
      expect(opened, unorderedEquals(['s.pdf', 'b.pdf']));

      opened.clear();
      final again = await service().readDocuments().last;
      expect(again.withoutText, 2);
      expect(opened, isEmpty);
    });

    test('what was read is kept across a restart; a changed file is read '
        'again', () async {
      final doc = await fixture.document(
        'Doc',
        'a.pdf',
        await fixture.pdf(['first text']),
      );
      await service().refreshRecords();
      await service().readDocuments().drain<void>();
      await index.close();
      index = openIndex();
      await service().readDocuments().drain<void>();
      expect(opened, ['a.pdf']);
      expect(await find('first'), isNotEmpty);

      final bytes = await fixture.pdf(['second text, longer']);
      await File(p.join(fixture.docs.path, 'a.pdf')).writeAsBytes(bytes);
      await (db.update(db.documentationFiles)
            ..where((t) => t.uuid.equalsValue(doc)))
          .write(DocumentationFilesCompanion(fileSize: Value(bytes.length)));
      await service().readDocuments().drain<void>();
      expect(await find('first'), isEmpty);
      expect(await find('second'), isNotEmpty);
    });

    test('the text of a deleted document goes', () async {
      final doc = await fixture.document('Doc', 'n.txt', utf8.encode('gone'));
      await service().readDocuments().drain<void>();
      expect((await index.documentStates()).keys, [doc]);
      await (db.delete(
        db.documentationFiles,
      )..where((t) => t.uuid.equalsValue(doc))).go();
      await service().readDocuments().drain<void>();
      expect(await index.documentStates(), isEmpty);
    });

    test('a file not on this device yet is read once it is', () async {
      await fixture.document('Doc', 'late.txt', null);
      final last = await service().readDocuments().last;
      expect(last.finished, isTrue);
      expect(last.withoutText, 0);
      await File(p.join(fixture.docs.path, 'late.txt')).writeAsString('hello');
      await service().refreshRecords();
      await service().readDocuments().drain<void>();
      expect(await find('hello'), isNotEmpty);
    });

    test('a failure that is not the file\'s is tried again', () async {
      await fixture.document('Doc', 'a.pdf', await fixture.pdf(['text']));
      readPdf = (_) async => throw Exception('invented failure');
      expect((await service().readDocuments().last).withoutText, 0);
      readPdf = readPdfText;
      await service().refreshRecords();
      await service().readDocuments().drain<void>();
      expect(await find('text'), isNotEmpty);
    });

    test('a file that took the app down twice is left alone', () async {
      final bytes = await fixture.pdf(['text']);
      final doc = await fixture.document('Doc', 'a.pdf', bytes);
      final signature = '${bytes.length}|null|a.pdf';
      await index.beginDocument(doc, signature, 1);
      await service().readDocuments().drain<void>();
      expect(opened, ['a.pdf']);

      opened.clear();
      await index.beginDocument(doc, signature, 2);
      expect((await service().readDocuments().last).withoutText, 1);
      expect(opened, isEmpty);
    });

    test(
      'stopping part way keeps what was read; the next run goes on',
      () async {
        for (var i = 0; i < 4; i++) {
          await fixture.document(
            'D$i',
            '$i.pdf',
            await fixture.pdf(['page $i']),
          );
        }
        await service().readDocuments().firstWhere((p) => p.done == 2);
        final read = opened.length;
        expect(read, lessThan(4));
        final s = service();
        // Two screens at once share the work instead of doing it twice.
        await Future.wait([
          s.readDocuments().drain<void>(),
          s.readDocuments().drain<void>(),
        ]);
        expect(opened, hasLength(4));
      },
    );
  });

  test('a damaged index file is replaced', () async {
    final file = File(p.join(root.path, 'c', 'index.db'));
    await file.create(recursive: true);
    await file.writeAsBytes(List.filled(8192, 7));
    await fixture.cave('Findable');
    await service().refreshRecords();
    expect(await find('findable'), isNotEmpty);
  });
}

class _NoLogger implements ChangeLogger {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _NoUser implements CurrentUserService {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
