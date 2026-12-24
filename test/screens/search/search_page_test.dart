import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/providers/search_providers.dart';
import 'package:speleoloc/screens/documents/viewers/documentation_file_viewer.dart';
import 'package:speleoloc/screens/search/search_page.dart';
import 'package:speleoloc/screens/search/search_result_tile.dart';
import 'package:speleoloc/services/search/search_models.dart';
import 'package:speleoloc/services/search/search_service.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/load_error_view.dart';

import '../../support/layout_harness.dart';
import '../../support/pdfium.dart';
import '../../support/pump_app.dart';
import '../../support/search_fixture.dart';

/// The search screen over canned results. Every name and text is invented.
void main() {
  useLayoutHarness();
  setUpAll(usePdfiumFromBuild);

  late Directory root;
  late AppDatabase db;
  late ProviderContainer container;
  late _FakeSearch search;

  setUp(() {
    root = Directory.systemTemp.createTempSync('speleoloc_search_page_');
    mockPathProvider(documents: root, temporary: root);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    search = _FakeSearch();
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        searchServiceProvider.overrideWithValue(search),
      ],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    root.deleteSync(recursive: true);
  });

  String t(String key, [Map<String, String>? params]) =>
      LocServ.inst.t(key, params);

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pump(const Duration(milliseconds: 300));
    await settleWithRealTime(tester, rounds: 2);
  }

  testWidgets('shows results by kind, with the match marked', (tester) async {
    search.answers['sifon'] = [
      _group(SearchKind.place, [
        _hit(SearchKind.place, 'Sifonul mic', context: 'Peștera Inventată'),
      ]),
      _group(SearchKind.document, [
        _hit(
          SearchKind.document,
          'Raport',
          snippet: 'lângă \uE000sifon\uE001 apa',
          page: 4,
          pageCount: 3,
        ),
      ], truncated: true),
    ];
    await pumpScreen(tester, container, const SearchPage());
    expect(find.text(t('search_intro')), findsOneWidget);

    await type(tester, 'sifon');

    expect(find.text('${t('search_kind_places')} (1)'), findsOneWidget);
    expect(find.text('${t('documentation')} (1+)'), findsOneWidget);
    expect(find.text('Peștera Inventată'), findsOneWidget);
    expect(
      find.text(
        LocServ.inst.plural('search_page_and_others', 2, {
          'page': '4',
          'count': '2',
        }),
      ),
      findsOneWidget,
    );
    final snippet = tester.widget<Text>(find.text('lângă sifon apa'));
    final marked = (snippet.textSpan! as TextSpan).children!
        .cast<TextSpan>()
        .where((s) => s.style?.fontWeight == FontWeight.bold);
    expect(marked.map((s) => s.text), ['sifon']);

    await tester.tap(find.widgetWithText(ChoiceChip, t('documentation')));
    await tester.pump();
    expect(find.text('Raport'), findsOneWidget);
    expect(find.text('Sifonul mic'), findsNothing);

    await tester.tap(find.byTooltip(t('search_clear')));
    await settleWithRealTime(tester, rounds: 2);
    expect(find.text(t('search_intro')), findsOneWidget);
  });

  testWidgets('says when nothing is found', (tester) async {
    await pumpScreen(tester, container, const SearchPage());
    await type(tester, 'nimic');
    expect(find.text(t('search_no_results')), findsOneWidget);
  });

  testWidgets('a slow answer does not replace a later one', (tester) async {
    final slow = Completer<List<SearchGroup>>();
    search.pending['a'] = slow;
    search.answers['ab'] = [
      _group(SearchKind.cave, [_hit(SearchKind.cave, 'Newer')]),
    ];
    await pumpScreen(tester, container, const SearchPage());
    await type(tester, 'a');
    await type(tester, 'ab');
    slow.complete([
      _group(SearchKind.cave, [_hit(SearchKind.cave, 'Older')]),
    ]);
    await settleWithRealTime(tester, rounds: 2);
    expect(find.text('Newer'), findsOneWidget);
    expect(find.text('Older'), findsNothing);
  });

  testWidgets('results follow the documents as they are read', (tester) async {
    await pumpScreen(tester, container, const SearchPage());
    await type(tester, 'galerie');
    expect(find.byType(SearchResultTile), findsNothing);

    search.reading.add(
      const DocumentReadProgress(done: 0, total: 3, withoutText: 0),
    );
    await settleWithRealTime(tester, rounds: 2);
    expect(
      find.text(t('search_reading_documents', {'done': '0', 'total': '3'})),
      findsOneWidget,
    );

    search.answers['galerie'] = [
      _group(SearchKind.document, [_hit(SearchKind.document, 'Ghid')]),
    ];
    search.reading.add(
      const DocumentReadProgress(done: 3, total: 3, withoutText: 1),
    );
    await settleWithRealTime(tester, rounds: 2);
    expect(find.text('Ghid'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(
      find.text(
        LocServ.inst.plural('search_documents_without_text', 1, {'count': '1'}),
      ),
      findsOneWidget,
    );
  });

  testWidgets('leaving stops the reading of documents', (tester) async {
    await pumpScreen(tester, container, const SearchPage());
    expect(search.reading.hasListener, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(search.reading.hasListener, isFalse);
  });

  testWidgets('offers a retry when the index cannot be filled', (tester) async {
    search.failing = true;
    await pumpScreen(tester, container, const SearchPage());
    expect(find.byType(LoadErrorView), findsOneWidget);

    search.failing = false;
    await tester.tap(find.text(t('retry')));
    await settleWithRealTime(tester, rounds: 2);
    expect(find.byType(LoadErrorView), findsNothing);
  });

  testWidgets('a PDF opens on the page that matched', (tester) async {
    final uuid = await tester.runAsync(() async {
      final fixture = SearchFixture(db, root);
      final bytes = await fixture.pdf(['Unu', 'Doi', 'Trei']);
      return fixture.document('Ghid', 'ghid.pdf', bytes);
    });
    search.answers['trei'] = [
      _group(SearchKind.document, [
        _hit(SearchKind.document, 'Ghid', uuid: uuid, page: 3, pageCount: 1),
      ]),
    ];
    await pumpScreen(tester, container, const SearchPage());
    await type(tester, 'trei');
    await tester.tap(find.text('Ghid'));
    await settleWithRealTime(tester);

    final viewer = tester.widget<DocumentationFileViewer>(
      find.byType(DocumentationFileViewer),
    );
    expect(viewer.initialPage, 3);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
}

SearchGroup _group(
  SearchKind kind,
  List<SearchHit> hits, {
  bool truncated = false,
}) => SearchGroup(kind: kind, hits: hits, truncated: truncated);

SearchHit _hit(
  SearchKind kind,
  String title, {
  Uuid? uuid,
  String context = '',
  String? snippet,
  int? page,
  int pageCount = 0,
}) => SearchHit(
  kind: kind,
  uuid: uuid ?? Uuid.v7(),
  title: MarkedText.parse(title),
  context: context,
  snippet: snippet == null ? null : MarkedText.parse(snippet),
  page: page,
  pageCount: pageCount,
);

class _FakeSearch implements SearchService {
  final answers = <String, List<SearchGroup>>{};
  final pending = <String, Completer<List<SearchGroup>>>{};
  final reading = StreamController<DocumentReadProgress>.broadcast();
  bool failing = false;

  @override
  Future<void> refreshRecords() async {
    if (failing) throw StateError('invented failure');
  }

  @override
  Future<List<SearchGroup>> search(String text) async =>
      pending[text]?.future ?? answers[text] ?? const [];

  @override
  Stream<DocumentReadProgress> readDocuments() => reading.stream;
}
