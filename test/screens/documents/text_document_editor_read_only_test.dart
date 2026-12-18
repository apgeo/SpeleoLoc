import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/documents/editors/text_document_editor_page.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import '../../support/pump_app.dart';

/// A stored text document the editor cannot safely hold — too large to lay
/// out in a text field, or not UTF-8 — opens read-only with a note saying
/// why, instead of freezing the screen or showing only an error.
void main() {
  late Directory docs;
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() async {
    docs = await Directory.systemTemp.createTemp('speleoloc_text_read_only_');
    mockPathProvider(documents: docs);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    await docs.delete(recursive: true);
  });

  DocumentationFile document(String name) => DocumentationFile(
    uuid: Uuid.v7(),
    title: 'Invented survey export',
    fileName: 'documentation_files/$name',
    fileSize: 1,
    fileType: 'text_document',
  );

  Future<void> store(WidgetTester tester, String name, List<int> bytes) =>
      tester.runAsync(() async {
        final file = File('${docs.path}/documentation_files/$name');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(bytes);
      });

  String note(String key) => LocServ.inst.t(key, {
    'limit': '${TextDocumentEditorPage.maxEditableBytes ~/ 1024}',
  });

  testWidgets('a file over the limit opens read-only, without Save', (
    tester,
  ) async {
    final line = 'A,${'9' * 60}\n'.codeUnits;
    final bytes = [
      for (var i = 0; i < TextDocumentEditorPage.maxEditableBytes ~/ 60; i++)
        ...line,
    ];
    expect(bytes.length, greaterThan(TextDocumentEditorPage.maxEditableBytes));
    await store(tester, 'doc_1_large.csv', bytes);
    await pumpScreen(
      tester,
      container,
      TextDocumentEditorPage(existingDoc: document('doc_1_large.csv')),
    );
    // The read-only view reads the file once more, after the editor did.
    await settleWithRealTime(tester, rounds: 4);

    expect(find.text(note('text_document_read_only_too_large')), findsOne);
    expect(find.byIcon(Icons.save), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(SelectableText), findsOne);
  });

  testWidgets('a file in a legacy code page opens read-only, without Save', (
    tester,
  ) async {
    // "Peștera" with the s-comma written as a single Windows-1250 byte.
    final bytes = [...'Pe'.codeUnits, 0xBA, ...'tera,-30\n'.codeUnits];
    await store(tester, 'doc_1_legacy.csv', bytes);
    await pumpScreen(
      tester,
      container,
      TextDocumentEditorPage(existingDoc: document('doc_1_legacy.csv')),
    );
    // The read-only view reads the file once more, after the editor did.
    await settleWithRealTime(tester, rounds: 4);

    expect(
      find.text(LocServ.inst.t('document_load_failed_title')),
      findsNothing,
    );
    expect(find.text(note('text_document_read_only_not_utf8')), findsOne);
    expect(find.byIcon(Icons.save), findsNothing);
    expect(
      tester.widget<SelectableText>(find.byType(SelectableText)).data,
      'Pe\u{FFFD}tera,-30\n',
    );
  });

  testWidgets('a UTF-8 file within the limit still opens for editing', (
    tester,
  ) async {
    await store(tester, 'doc_1_ok.csv', utf8.encode('Pe\u0219tera,-30\n'));
    await pumpScreen(
      tester,
      container,
      TextDocumentEditorPage(existingDoc: document('doc_1_ok.csv')),
    );

    expect(find.byIcon(Icons.save), findsOne);
    expect(find.text('Pe\u0219tera,-30\n'), findsOne);
    expect(find.byType(SelectableText), findsNothing);
  });
}
