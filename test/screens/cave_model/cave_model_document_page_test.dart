import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/model_viewer_providers.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_model/cave_model_document_page.dart';
import 'package:speleoloc/screens/cave_model/cave_model_viewer_page.dart';
import 'package:speleoloc/services/cave_model/cave_model_locator.dart';

class _Locator extends Fake implements CaveModelLocator {
  _Locator(this.reply);

  final Future<Uuid?> Function() reply;
  final asked = <Uuid>[];

  @override
  Future<Uuid?> caveOf(DocumentationFile model) {
    asked.add(model.uuid);
    return reply();
  }
}

/// A survey model opened from its document: the viewer comes up once the
/// cave it hangs on is known.
void main() {
  late AppDatabase db;
  final doc = DocumentationFile(
    uuid: Uuid.v7(),
    title: 'invented.lox',
    fileName: 'documentation_files/invented.lox',
    fileSize: 1,
    fileType: 'survey_model',
    updatedAt: 0,
  );

  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() => db.close());

  Future<_Locator> show(
    WidgetTester tester,
    Future<Uuid?> Function() reply,
  ) async {
    final locator = _Locator(reply);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          caveModelLocatorProvider.overrideWithValue(locator),
          // No WebView in a widget test: the viewer page shows its
          // unavailable notice, which is enough to tell it was built.
          modelViewerBuilderProvider.overrideWithValue(null),
        ],
        child: MaterialApp(
          home: CaveModelDocumentPage(
            file: File('test_data/cave_models/test_cave.lox'),
            doc: doc,
          ),
        ),
      ),
    );
    return locator;
  }

  /// Drift closes a watched query on a zero-length timer once the screen
  /// lets go of it; the screen is taken down inside the test so that timer
  /// runs before the test ends.
  Future<void> end(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  CaveModelViewerPage viewer(WidgetTester tester) =>
      tester.widget<CaveModelViewerPage>(find.byType(CaveModelViewerPage));

  testWidgets('waits for the cave before showing the viewer', (tester) async {
    final reply = Completer<Uuid?>();
    final locator = await show(tester, () => reply.future);

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byType(CaveModelViewerPage), findsNothing);
    expect(locator.asked, [doc.uuid]);

    final cave = Uuid.v7();
    reply.complete(cave);
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(viewer(tester).caveUuid, cave);
    expect(viewer(tester).model, doc);
    expect(viewer(tester).title, 'invented.lox');
    await end(tester);
  });

  testWidgets('a model on no cave opens without one, to be looked at', (
    tester,
  ) async {
    await show(tester, () async => null);
    await tester.pump();

    expect(viewer(tester).caveUuid, isNull);
    await end(tester);
  });

  testWidgets('a cave that cannot be looked up does not block the viewer', (
    tester,
  ) async {
    await show(tester, () => Future<Uuid?>.error(Exception('invented')));
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(viewer(tester).caveUuid, isNull);
    await end(tester);
  });

  testWidgets('the cave is looked up once, and a rebuild keeps the viewer', (
    tester,
  ) async {
    final locator = await show(tester, () async => Uuid.v7());
    await tester.pump();
    final shown = tester.element(find.byType(CaveModelViewerPage));

    // The theme changing rebuilds the page's subtree.
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          caveModelLocatorProvider.overrideWithValue(locator),
          modelViewerBuilderProvider.overrideWithValue(null),
        ],
        child: MaterialApp(
          theme: ThemeData.light(),
          home: CaveModelDocumentPage(
            file: File('test_data/cave_models/test_cave.lox'),
            doc: doc,
          ),
        ),
      ),
    );
    await tester.pump();

    // The same viewer, not a new one after a spinner: it holds the WebView.
    expect(tester.element(find.byType(CaveModelViewerPage)), same(shown));
    expect(locator.asked, hasLength(1));
    await end(tester);
  });
}
