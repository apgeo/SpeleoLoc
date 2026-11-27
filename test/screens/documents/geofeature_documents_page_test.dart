import 'dart:io';

import 'package:drift/drift.dart' show BooleanExpressionOperators, Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/documents/document_format_registry.dart';
import 'package:speleoloc/screens/geofeature_documents_page.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/documents_controller.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';

import '../../support/layout_harness.dart';
import '../../support/pump_app.dart';

/// Reads the real repository but refuses every rename.
class _RenameFails implements IDocumentationRepository {
  _RenameFails(this._real);

  final IDocumentationRepository _real;
  int renameCalls = 0;

  @override
  Future<List<DocumentationFile>> getDocumentationFiles({
    DocumentationGeofeatureLink? parentLink,
  }) => _real.getDocumentationFiles(parentLink: parentLink);

  @override
  Future<bool> renameDocumentationFile({
    required Uuid uuid,
    required String title,
  }) async {
    renameCalls++;
    throw StateError('invented write failure');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The documents page of a geofeature: view modes, collapsing a category,
/// search, the long-press menu per kind of document, and renaming from it.
/// Every document is invented and its file is absent from the (invented)
/// documents folder, so thumbnails fall back to icons.
void main() {
  useLayoutHarness();

  setUpAll(() {
    if (DocumentFormatRegistry.instance.handlerById('audio') == null) {
      registerBuiltInDocumentFormats();
    }
  });

  // title, file name, type, size in bytes, created at, description
  const fixtures = <(String, String, String, int, int, String?)>[
    ('Entrance sketch', 'documentation_files/a1.jpg', 'photo', 2048, 5, null),
    ('Shaft photo', 'documentation_files/a2.png', 'photo', 1048576, 1, null),
    (
      'Survey notes',
      'documentation_files/a3.txt',
      'text_document',
      512,
      3,
      'x',
    ),
    ('Echo recording', 'documentation_files/a4.wav', 'audio', 4096, 2, null),
    ('Drip recording', 'documentation_files/a5.mp3', 'audio', 4096, 4, null),
    ('Cave scan', 'documentation_files/a6.lox', 'survey_model', 900, 6, null),
    (
      'Rift report',
      'documentation_files/a7.pdf',
      'text_document',
      700,
      7,
      null,
    ),
    ('Clip', 'documentation_files/a8.mp4', 'video', 800, 8, null),
    ('Club website', '', 'web_link', 0, 9, 'about the rift survey'),
  ];

  late AppDatabase db;
  late ProviderContainer container;
  late Directory docsDir;
  late IDocumentationRepository repo;

  Future<void> seed(AppDatabase target) async {
    for (final f in fixtures) {
      await target.insertDocumentationFile(
        companion: DocumentationFilesCompanion.insert(
          uuid: Uuid.v7(),
          title: f.$1,
          fileName: f.$2,
          fileSize: f.$4,
          fileType: f.$3,
        ).copyWith(createdAt: Value(f.$5), description: Value(f.$6)),
      );
    }
  }

  /// Builds the page over [seeded] documents; [override] replaces the
  /// repository the page reads and writes through.
  Future<void> openPage(
    WidgetTester tester, {
    bool seeded = true,
    IDocumentationRepository Function(IDocumentationRepository real)? override,
  }) async {
    tester.view.physicalSize = const Size(800, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      if (seeded) await seed(db);
    });
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    repo = container.read(documentationRepositoryProvider);
    if (override != null) {
      container.dispose();
      final wrapped = override(repo);
      container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          documentationRepositoryProvider.overrideWithValue(wrapped),
        ],
      );
    }
    initRootContainer(container);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
      container.dispose();
      await tester.runAsync(db.close);
    });
    await pumpScreen(
      tester,
      container,
      const GeofeatureDocumentsPage(
        source: DocumentsSource.all(geofeatureTitle: 'All documents'),
      ),
    );
  }

  setUp(() {
    docsDir = Directory.systemTemp.createTempSync('speleoloc_docs_page_');
    mockPathProvider(documents: docsDir);
    addTearDown(() => docsDir.deleteSync(recursive: true));
  });

  String label(String key) => LocServ.inst.t(key);

  Finder title(String t) => find.text(t);
  Future<void> pick(WidgetTester tester, String tooltipKey) async {
    await tester.tap(find.byTooltip(label(tooltipKey)));
    await tester.pumpAndSettle();
  }

  Future<void> search(WidgetTester tester, String query) async {
    await tester.enterText(find.byType(TextField), query);
    await tester.pumpAndSettle();
  }

  /// "Photo (2)", as the category header reads.
  Finder header(String typeKey, int count) =>
      find.text('${label(typeKey)} ($count)');

  Future<void> collapse(WidgetTester tester, String typeKey, int count) async {
    await tester.tap(header(typeKey, count));
    await tester.pumpAndSettle();
  }

  /// The values of the entries of the long-press menu, in order.
  List<String> menuValues(WidgetTester tester) => [
    for (final w in tester.widgetList<PopupMenuItem<String>>(
      find.byType(PopupMenuItem<String>),
    ))
      w.value!,
  ];

  Future<List<String>> openMenu(WidgetTester tester, String docTitle) async {
    await tester.longPress(title(docTitle));
    await tester.pumpAndSettle();
    return menuValues(tester);
  }

  Future<void> closeMenu(WidgetTester tester) async {
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
  }

  double top(WidgetTester tester, String t) => tester.getTopLeft(title(t)).dy;

  // The entries each kind of stored document offers: View needs a viewer
  // for the format, Edit an editor that can take this very file, and
  // Rename is always there.
  const expected = <String, List<String>>{
    'Entrance sketch': ['view', 'edit', 'rename'], // jpg: viewer + editor
    'Survey notes': ['view', 'edit', 'rename'], // txt
    'Echo recording': ['view', 'edit', 'rename'], // wav is editable
    'Drip recording': ['view', 'rename'], // mp3 is not
    'Cave scan': ['view', 'rename'], // 3D model: viewer only
    'Rift report': ['view', 'rename'], // pdf: viewer only
    'Clip': ['rename'], // video: neither
    'Club website': ['rename'], // no file at all
  };

  const photos = ['Entrance sketch', 'Shaft photo'];
  const others = [
    'Survey notes',
    'Echo recording',
    'Drip recording',
    'Cave scan',
    'Rift report',
    'Clip',
    'Club website',
  ];

  group('view modes', () {
    testWidgets('list shows every document as a tile, sorted by title', (
      tester,
    ) async {
      await openPage(tester);

      expect(find.byType(ListTile), findsNWidgets(fixtures.length));
      expect(find.byType(Card), findsNothing);
      // The sort is by title, ascending, case-insensitive.
      final order = [for (final f in fixtures) f.$1]..sort();
      for (var i = 1; i < order.length; i++) {
        expect(top(tester, order[i]), greaterThan(top(tester, order[i - 1])));
      }
      // A tile says what kind of file it is and how big.
      expect(find.text('${label('doc_type_photo')}  •  2.0 KB'), findsOne);
      expect(find.text('${label('doc_type_photo')}  •  1.0 MB'), findsOne);
      expect(find.text('${label('doc_type_text')}  •  512 B'), findsOne);
      // No category headers in the flat modes.
      expect(header('doc_type_photo', 2), findsNothing);
    });

    testWidgets('grid shows every document as a card, no tiles', (
      tester,
    ) async {
      await openPage(tester);
      await pick(tester, 'view_grid');

      expect(find.byType(Card), findsNWidgets(fixtures.length));
      expect(find.byType(ListTile), findsNothing);
      expect(header('doc_type_photo', 2), findsNothing);
      for (final f in fixtures) {
        expect(title(f.$1), findsOneWidget, reason: f.$1);
      }
    });

    testWidgets('list by category groups by type with counts', (tester) async {
      await openPage(tester);
      await pick(tester, 'view_list_by_category');

      expect(header('doc_type_photo', 2), findsOneWidget);
      expect(header('doc_type_audio', 2), findsOneWidget);
      expect(header('doc_type_text', 2), findsOneWidget);
      expect(header('doc_type_survey_model', 1), findsOneWidget);
      expect(header('doc_type_video', 1), findsOneWidget);
      expect(header('doc_type_web_link', 1), findsOneWidget);
      expect(find.byType(ListTile), findsNWidgets(fixtures.length));
      // Groups come in the alphabetical order of their type key.
      expect(
        tester.getTopLeft(header('doc_type_audio', 2)).dy,
        lessThan(tester.getTopLeft(header('doc_type_photo', 2)).dy),
      );
      expect(
        tester.getTopLeft(header('doc_type_photo', 2)).dy,
        lessThan(tester.getTopLeft(header('doc_type_video', 1)).dy),
      );
    });

    testWidgets('grid by category groups cards under the same headers', (
      tester,
    ) async {
      await openPage(tester);
      await pick(tester, 'view_grid_by_category');

      expect(header('doc_type_photo', 2), findsOneWidget);
      expect(header('doc_type_audio', 2), findsOneWidget);
      expect(find.byType(Card), findsNWidgets(fixtures.length));
      expect(find.byType(ListTile), findsNothing);
    });

    testWidgets('horizontal grid shows a rows selector that sets the rows', (
      tester,
    ) async {
      await openPage(tester);
      expect(find.text(label('rows')), findsNothing);

      await pick(tester, 'view_grid_horizontal');

      expect(find.text(label('rows')), findsOneWidget);
      expect(header('doc_type_photo', 2), findsOneWidget);
      expect(find.byType(Card), findsNWidgets(fixtures.length));
      int rows() {
        final grid = tester.widget<GridView>(find.byType(GridView).first);
        return (grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
            .crossAxisCount;
      }

      expect(rows(), 2);
      await tester.tap(find.text('3'));
      await tester.pumpAndSettle();
      expect(rows(), 3);
      await tester.tap(find.text('1'));
      await tester.pumpAndSettle();
      expect(rows(), 1);
    });

    testWidgets('leaving the horizontal grid hides the rows selector', (
      tester,
    ) async {
      await openPage(tester);
      await pick(tester, 'view_grid_horizontal');
      await pick(tester, 'view_list');

      expect(find.text(label('rows')), findsNothing);
      expect(find.byType(ListTile), findsNWidgets(fixtures.length));
    });
  });

  group('collapsing a category', () {
    const modes = {
      'list by category': 'view_list_by_category',
      'grid by category': 'view_grid_by_category',
      'horizontal grid': 'view_grid_horizontal',
    };

    for (final mode in modes.entries) {
      testWidgets('${mode.key}: a header hides its group and shows it again', (
        tester,
      ) async {
        await openPage(tester);
        await pick(tester, mode.value);

        await collapse(tester, 'doc_type_photo', 2);

        for (final t in photos) {
          expect(title(t), findsNothing, reason: t);
        }
        for (final t in others) {
          expect(title(t), findsOneWidget, reason: t);
        }
        // The count in the header stays: it is the group, not what is shown.
        expect(header('doc_type_photo', 2), findsOneWidget);
        expect(find.byIcon(Icons.expand_more), findsOneWidget);

        await collapse(tester, 'doc_type_photo', 2);

        for (final t in [...photos, ...others]) {
          expect(title(t), findsOneWidget, reason: t);
        }
        expect(find.byIcon(Icons.expand_more), findsNothing);
      });
    }

    testWidgets('groups collapse independently of each other', (tester) async {
      await openPage(tester);
      await pick(tester, 'view_list_by_category');

      await collapse(tester, 'doc_type_photo', 2);
      await collapse(tester, 'doc_type_audio', 2);

      expect(title('Echo recording'), findsNothing);
      expect(title('Drip recording'), findsNothing);
      expect(title('Entrance sketch'), findsNothing);
      expect(title('Survey notes'), findsOneWidget);
      expect(find.byIcon(Icons.expand_more), findsNWidgets(2));
    });

    testWidgets('the collapsed set survives a change of category mode', (
      tester,
    ) async {
      await openPage(tester);
      await pick(tester, 'view_list_by_category');
      await collapse(tester, 'doc_type_photo', 2);

      await pick(tester, 'view_grid_by_category');
      expect(title('Entrance sketch'), findsNothing);
      expect(title('Survey notes'), findsOneWidget);

      await pick(tester, 'view_grid_horizontal');
      expect(title('Entrance sketch'), findsNothing);
      expect(find.byIcon(Icons.expand_more), findsOneWidget);
    });

    testWidgets('flat modes ignore the collapsed set', (tester) async {
      await openPage(tester);
      await pick(tester, 'view_list_by_category');
      await collapse(tester, 'doc_type_photo', 2);

      await pick(tester, 'view_list');
      expect(find.byType(ListTile), findsNWidgets(fixtures.length));
      await pick(tester, 'view_grid');
      expect(find.byType(Card), findsNWidgets(fixtures.length));

      // Back in a category mode the group is still collapsed.
      await pick(tester, 'view_list_by_category');
      expect(title('Entrance sketch'), findsNothing);
    });
  });

  group('search', () {
    const modes = [
      'view_list',
      'view_list_by_category',
      'view_grid',
      'view_grid_by_category',
      'view_grid_horizontal',
    ];

    for (final mode in modes) {
      testWidgets('$mode: filters by title, case-insensitively', (
        tester,
      ) async {
        await openPage(tester);
        await pick(tester, mode);

        await search(tester, 'RECORDING');

        expect(title('Echo recording'), findsOneWidget);
        expect(title('Drip recording'), findsOneWidget);
        for (final t in [...photos, 'Survey notes', 'Cave scan', 'Clip']) {
          expect(title(t), findsNothing, reason: t);
        }
      });
    }

    testWidgets('matches the file name and the description too', (
      tester,
    ) async {
      await openPage(tester);

      await search(tester, 'a2.png');
      expect(title('Shaft photo'), findsOneWidget);
      expect(find.byType(ListTile), findsOneWidget);

      // Only the web link's description says "rift survey"; the report is
      // called "Rift report", which does not contain it.
      await search(tester, 'rift survey');
      expect(title('Club website'), findsOneWidget);
      expect(find.byType(ListTile), findsOneWidget);
    });

    testWidgets('does not match the directory the file is stored in', (
      tester,
    ) async {
      await openPage(tester);

      // Every stored name starts with "documentation_files/"; none of the
      // titles, base names or descriptions contains these.
      await search(tester, 'documentation_files');
      expect(find.byType(ListTile), findsNothing);

      // "o" is in the directory of every document, but not in every title,
      // base name or description (the cave scan
      // matches through "a6.lox"), so the sketch and the clip stay out.
      await search(tester, 'o');
      expect(title('Clip'), findsNothing);
      expect(title('Entrance sketch'), findsNothing);
      expect(title('Survey notes'), findsOneWidget);
      expect(find.byType(ListTile), findsNWidgets(7));
    });

    testWidgets('ignores surrounding blanks', (tester) async {
      await openPage(tester);

      await search(tester, '   shaft  ');

      expect(title('Shaft photo'), findsOneWidget);
      expect(find.byType(ListTile), findsOneWidget);
    });

    testWidgets('a group with no match loses its header; counts follow', (
      tester,
    ) async {
      await openPage(tester);
      await pick(tester, 'view_list_by_category');

      // The report by title, the web link by description.
      await search(tester, 'rift');
      expect(header('doc_type_text', 1), findsOneWidget);
      expect(header('doc_type_web_link', 1), findsOneWidget);
      expect(header('doc_type_video', 1), findsNothing);
      expect(header('doc_type_photo', 2), findsNothing);
      expect(find.byType(ListTile), findsNWidgets(2));

      await search(tester, 'entrance');
      expect(header('doc_type_photo', 1), findsOneWidget);
      expect(header('doc_type_photo', 2), findsNothing);
      expect(header('doc_type_audio', 2), findsNothing);
      expect(find.byType(ListTile), findsOneWidget);
    });

    testWidgets('a collapsed group stays collapsed while the search changes', (
      tester,
    ) async {
      await openPage(tester);
      await pick(tester, 'view_list_by_category');
      await collapse(tester, 'doc_type_audio', 2);

      await search(tester, 'recording');
      expect(title('Echo recording'), findsNothing);
      expect(header('doc_type_audio', 2), findsOneWidget);
      expect(find.byIcon(Icons.expand_more), findsOneWidget);

      await search(tester, '');
      expect(title('Echo recording'), findsNothing);
      expect(title('Survey notes'), findsOneWidget);
    });

    testWidgets('the clear button empties the field and restores the list', (
      tester,
    ) async {
      await openPage(tester);
      expect(find.byIcon(Icons.clear), findsNothing);

      await search(tester, 'shaft');
      expect(find.byType(ListTile), findsOneWidget);

      await tester.tap(find.byIcon(Icons.clear));
      await tester.pumpAndSettle();

      expect(find.byType(ListTile), findsNWidgets(fixtures.length));
      expect(find.byIcon(Icons.clear), findsNothing);
    });

    testWidgets('a search with no match says there are no documents', (
      tester,
    ) async {
      await openPage(tester);

      await search(tester, 'no such invented document');

      expect(find.text(label('no_documents')), findsOneWidget);
      expect(find.byType(ListTile), findsNothing);
      // The controls stay, so the search can be changed.
      expect(find.byType(TextField), findsOneWidget);
    });
  });

  group('sorting', () {
    testWidgets('choosing the active field flips the direction', (
      tester,
    ) async {
      await openPage(tester);
      expect(
        top(tester, 'Clip'),
        lessThan(top(tester, 'Survey notes')),
        reason: 'ascending by title',
      );

      await tester.tap(find.byTooltip(label('sort_by')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label('title')).last);
      await tester.pumpAndSettle();

      expect(top(tester, 'Survey notes'), lessThan(top(tester, 'Clip')));
    });

    testWidgets('sorting by date puts the oldest first', (tester) async {
      await openPage(tester);

      await tester.tap(find.byTooltip(label('sort_by')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label('doc_sort_date')));
      await tester.pumpAndSettle();

      // created at 1 (Shaft photo) ... 9 (Club website)
      expect(
        top(tester, 'Shaft photo'),
        lessThan(top(tester, 'Echo recording')),
      );
      expect(
        top(tester, 'Echo recording'),
        lessThan(top(tester, 'Survey notes')),
      );
      expect(top(tester, 'Clip'), lessThan(top(tester, 'Club website')));
    });
  });

  group('empty state', () {
    testWidgets('a place with no documents says so, in every mode', (
      tester,
    ) async {
      await openPage(tester, seeded: false);

      expect(find.text(label('no_documents')), findsOneWidget);
      expect(find.byType(ListTile), findsNothing);

      for (final mode in [
        'view_grid',
        'view_list_by_category',
        'view_grid_by_category',
        'view_grid_horizontal',
      ]) {
        await pick(tester, mode);
        expect(find.text(label('no_documents')), findsOneWidget, reason: mode);
        expect(find.byType(Card), findsNothing, reason: mode);
      }
    });
  });

  group('long-press menu', () {
    for (final e in expected.entries) {
      testWidgets('${e.key} offers ${e.value.join(', ')}', (tester) async {
        await openPage(tester);

        expect(await openMenu(tester, e.key), e.value);

        await closeMenu(tester);
        expect(find.byType(PopupMenuItem<String>), findsNothing);
      });
    }

    testWidgets('the entries carry their labels', (tester) async {
      await openPage(tester);
      await openMenu(tester, 'Entrance sketch');

      expect(find.text(label('open_viewer')), findsOneWidget);
      expect(find.text(label('edit')), findsOneWidget);
      expect(find.text(label('rename_document')), findsOneWidget);
    });

    for (final mode in [
      'view_grid',
      'view_list_by_category',
      'view_grid_by_category',
      'view_grid_horizontal',
    ]) {
      testWidgets('$mode: a long press opens the same menu', (tester) async {
        await openPage(tester);
        await pick(tester, mode);

        expect(await openMenu(tester, 'Drip recording'), ['view', 'rename']);
      });
    }
  });

  group('renaming from the menu', () {
    Future<void> chooseRename(WidgetTester tester, String docTitle) async {
      await openMenu(tester, docTitle);
      await tester.tap(find.text(label('rename_document')));
      await tester.pumpAndSettle();
    }

    Future<void> saveTitle(WidgetTester tester, String newTitle) async {
      await tester.enterText(find.byType(TextFormField), newTitle);
      await tester.tap(find.text(label('save')));
      await settleWithRealTime(tester);
      await tester.pumpAndSettle();
    }

    Future<DocumentationFile> stored(WidgetTester tester, String uuidOf) async {
      final all = (await tester.runAsync(() => repo.getDocumentationFiles()))!;
      return all.singleWhere((d) => d.title == uuidOf);
    }

    testWidgets('the dialog starts from the current title', (tester) async {
      await openPage(tester);

      await chooseRename(tester, 'Survey notes');

      expect(find.text(label('rename_document_title')), findsOneWidget);
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField))
            .controller!
            .text,
        'Survey notes',
      );
    });

    testWidgets('a new title shows in the list, and is stored', (tester) async {
      await openPage(tester);

      await chooseRename(tester, 'Survey notes');
      await saveTitle(tester, '  Notes of the second dive  ');

      expect(find.byType(AlertDialog), findsNothing);
      expect(title('Notes of the second dive'), findsOneWidget);
      expect(title('Survey notes'), findsNothing);
      expect(find.byType(ListTile), findsNWidgets(fixtures.length));
      // Stored trimmed; the file and its type are what they were.
      final row = await stored(tester, 'Notes of the second dive');
      expect(row.fileName, 'documentation_files/a3.txt');
      expect(row.fileType, 'text_document');
      expect(row.fileSize, 512);
    });

    testWidgets('the list is sorted again under the new title', (tester) async {
      await openPage(tester);
      expect(top(tester, 'Clip'), lessThan(top(tester, 'Survey notes')));

      await chooseRename(tester, 'Clip');
      await saveTitle(tester, 'Zebra crossing');

      expect(
        top(tester, 'Zebra crossing'),
        greaterThan(top(tester, 'Survey notes')),
      );
    });

    testWidgets('the change is logged for sync', (tester) async {
      await openPage(tester);

      await chooseRename(tester, 'Survey notes');
      await saveTitle(tester, 'Notes of the second dive');

      final row = await stored(tester, 'Notes of the second dive');
      final log = (await tester.runAsync(
        () =>
            (db.select(db.changeLog)..where(
                  (t) =>
                      t.entityUuid.equalsValue(row.uuid) &
                      t.changeType.equals(ChangeType.update),
                ))
                .get(),
      ))!;
      expect(log, hasLength(1));
      expect(log.single.entityTable, 'documentation_files');
    });

    testWidgets('a rename works from every kind of document', (tester) async {
      await openPage(tester);

      for (final entry in expected.entries) {
        final renamed = 'Renamed ${entry.key}';
        await chooseRename(tester, entry.key);
        await saveTitle(tester, renamed);
        expect(title(renamed), findsOneWidget, reason: entry.key);
        expect(title(entry.key), findsNothing, reason: entry.key);
      }
    });

    testWidgets('cancelling changes nothing', (tester) async {
      await openPage(tester);

      await chooseRename(tester, 'Survey notes');
      await tester.enterText(find.byType(TextFormField), 'Changed my mind');
      await tester.tap(find.text(label('cancel')));
      await settleWithRealTime(tester);
      await tester.pumpAndSettle();

      expect(title('Survey notes'), findsOneWidget);
      expect(title('Changed my mind'), findsNothing);
      final all = (await tester.runAsync(() => repo.getDocumentationFiles()))!;
      expect(all.map((d) => d.title), contains('Survey notes'));
    });

    testWidgets('keeping the same title is not a change', (tester) async {
      await openPage(tester);

      await chooseRename(tester, 'Survey notes');
      await tester.tap(find.text(label('save')));
      await settleWithRealTime(tester);
      await tester.pumpAndSettle();

      expect(title('Survey notes'), findsOneWidget);
      final updates = (await tester.runAsync(
        () => (db.select(
          db.changeLog,
        )..where((t) => t.changeType.equals(ChangeType.update))).get(),
      ))!;
      expect(updates, isEmpty);
    });

    testWidgets('an empty title is refused and the dialog stays', (
      tester,
    ) async {
      await openPage(tester);

      await chooseRename(tester, 'Survey notes');
      await tester.enterText(find.byType(TextFormField), '   ');
      await tester.tap(find.text(label('save')));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text(label('title_required')), findsOneWidget);
    });

    testWidgets('the search and the collapsed groups survive a rename', (
      tester,
    ) async {
      await openPage(tester);
      await pick(tester, 'view_list_by_category');
      await collapse(tester, 'doc_type_photo', 2);
      await search(tester, 'recording');

      await chooseRename(tester, 'Drip recording');
      await saveTitle(tester, 'Dripping recording');

      // Still filtered, still grouped, the photos still collapsed.
      expect(title('Dripping recording'), findsOneWidget);
      expect(title('Echo recording'), findsOneWidget);
      expect(find.byType(ListTile), findsNWidgets(2));
      await search(tester, '');
      expect(title('Entrance sketch'), findsNothing);
      expect(title('Survey notes'), findsOneWidget);
    });

    testWidgets('a rename that no longer matches the search leaves the list', (
      tester,
    ) async {
      await openPage(tester);
      await search(tester, 'recording');

      await chooseRename(tester, 'Drip recording');
      await saveTitle(tester, 'Drops');

      expect(title('Drops'), findsNothing);
      expect(title('Echo recording'), findsOneWidget);
      await search(tester, '');
      expect(title('Drops'), findsOneWidget);
    });

    testWidgets('in the grid the new title shows on the card', (tester) async {
      await openPage(tester);
      await pick(tester, 'view_grid');

      await chooseRename(tester, 'Cave scan');
      await saveTitle(tester, 'Scan of the rift');

      expect(title('Scan of the rift'), findsOneWidget);
      expect(title('Cave scan'), findsNothing);
      expect(find.byType(Card), findsNWidgets(fixtures.length));
    });

    testWidgets('a failed save keeps the old title', (tester) async {
      late _RenameFails failing;
      await openPage(tester, override: (real) => failing = _RenameFails(real));

      await chooseRename(tester, 'Survey notes');
      await saveTitle(tester, 'Never saved');

      expect(failing.renameCalls, 1);
      expect(title('Survey notes'), findsOneWidget);
      expect(title('Never saved'), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
    });
  });
}
