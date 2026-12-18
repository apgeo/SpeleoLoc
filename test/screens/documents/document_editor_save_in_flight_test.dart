import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show FlutterQuillLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/documents/editors/rich_text_editor_page.dart';
import 'package:speleoloc/screens/documents/editors/text_document_editor_page.dart';
import 'package:speleoloc/services/documentation_repository.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import '../../support/pump_app.dart';

/// Holds a new document's save open until the test lets it finish.
class _GatedDocumentationRepository extends DocumentationRepository {
  _GatedDocumentationRepository(super.db, super.logger, super.currentUser);

  final gate = Completer<void>();

  @override
  Future<DocumentationGeofeatureLink?> getDocumentationParentLink({
    Uuid? caveUuid,
    Uuid? cavePlaceUuid,
    Uuid? caveAreaUuid,
  }) async {
    await gate.future;
    return super.getDocumentationParentLink(
      caveUuid: caveUuid,
      cavePlaceUuid: cavePlaceUuid,
      caveAreaUuid: caveAreaUuid,
    );
  }
}

/// Back pressed while a new document is being saved neither asks about
/// unsaved changes nor lets a second Save store the document twice: the
/// save in flight closes the editor itself.
void main() {
  late Directory docs;
  late AppDatabase db;
  late ProviderContainer container;
  late _GatedDocumentationRepository repository;

  setUp(() async {
    docs = await Directory.systemTemp.createTemp('speleoloc_editor_saving_');
    mockPathProvider(documents: docs);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        documentationRepositoryProvider.overrideWith((ref) {
          return repository = _GatedDocumentationRepository(
            ref.watch(appDatabaseProvider),
            ref.watch(changeLoggerProvider),
            ref.watch(currentUserServiceProvider),
          );
        }),
      ],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    await docs.delete(recursive: true);
  });

  /// Opens [editor] over a home page and returns what it closed with.
  Future<Future<bool?>> open(WidgetTester tester, Widget editor) async {
    await tester.runAsync(() => setAutoToursDisabled(true));
    late Future<bool?> closed;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: const [
            FlutterQuillLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => closed = Navigator.push<bool>(
                context,
                MaterialPageRoute(builder: (_) => editor),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settleWithRealTime(tester, rounds: 4);
    return closed;
  }

  Future<void> saveThenPressBack(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.save));
    await settleWithRealTime(tester, rounds: 4);
    expect(find.byIcon(Icons.save), findsNothing, reason: 'still saving');

    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(navigator.maybePop());
    await settleWithRealTime(tester, rounds: 2);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text(LocServ.inst.t('unsaved_changes')), findsNothing);
  }

  Future<int> storedDocuments(WidgetTester tester) async =>
      (await tester.runAsync(
        () => db.select(db.documentationFiles).get(),
      ))!.length;

  testWidgets('plain-text editor', (tester) async {
    final closed = await open(tester, const TextDocumentEditorPage());
    await tester.enterText(find.byType(TextField).first, 'Invented note');
    await tester.enterText(find.byType(TextField).last, 'Invented passage');

    await saveThenPressBack(tester);
    repository.gate.complete();
    await settleWithRealTime(tester, rounds: 20);

    expect(find.byType(TextDocumentEditorPage), findsNothing);
    expect(await closed, isTrue);
    expect(await storedDocuments(tester), 1);
  });

  testWidgets('rich-text editor', (tester) async {
    final closed = await open(tester, const RichTextEditorPage());
    await tester.enterText(find.byType(TextField).first, 'Invented note');

    await saveThenPressBack(tester);
    repository.gate.complete();
    await settleWithRealTime(tester, rounds: 20);

    expect(find.byType(RichTextEditorPage), findsNothing);
    expect(await closed, isTrue);
    expect(await storedDocuments(tester), 1);
  });
}
