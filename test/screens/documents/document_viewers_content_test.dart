import 'dart:convert';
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
import 'package:speleoloc/screens/documents/document_format_registry.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import '../../support/pump_app.dart';

/// Opened without a cave or place, as in the all-documents browser, a
/// rich-text or Markdown document shows its content, not the placeholder
/// page for files the app cannot show.
void main() {
  late Directory dir;
  late AppDatabase db;
  late ProviderContainer container;
  final registry = DocumentFormatRegistry();
  registerBuiltInDocumentFormats(registry);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('speleoloc_doc_viewers_');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<void> open(WidgetTester tester, String name, String content) async {
    final file = (await tester.runAsync(
      () => File('${dir.path}/$name').writeAsString(content),
    ))!;
    final opener = registry.buildBestOpener(
      file: file,
      doc: DocumentationFile(
        uuid: Uuid.v7(),
        title: 'Invented note',
        fileName: 'documentation_files/$name',
        fileSize: content.length,
        fileType: 'text_document',
      ),
    );
    await pumpScreen(
      tester,
      container,
      opener!,
      delegates: const [
        FlutterQuillLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
    );
  }

  Finder placeholderSave() =>
      find.widgetWithText(ElevatedButton, LocServ.inst.t('save'));

  testWidgets('a rich-text document shows its formatted text', (tester) async {
    await open(
      tester,
      'doc_1_note.qldoc',
      jsonEncode([
        {
          'insert': 'Invented sump',
          'attributes': {'bold': true},
        },
        {'insert': ' beyond the second pitch\n'},
      ]),
    );

    expect(placeholderSave(), findsNothing);
    expect(
      find.textContaining(
        'Invented sump beyond the second pitch',
        findRichText: true,
      ),
      findsWidgets,
    );
    // Read-only: the edit button, not the viewer, leads to the editor.
    expect(find.byIcon(Icons.edit), findsOne);
    expect(find.byIcon(Icons.save), findsNothing);
  });

  testWidgets('a rich-text document that is not a delta says so', (
    tester,
  ) async {
    await open(tester, 'doc_1_broken.qldoc', 'not a delta');

    expect(tester.takeException(), isNull);
    expect(find.text(LocServ.inst.t('text_file_preview_failed')), findsOne);
  });

  testWidgets('a Markdown document shows its text', (tester) async {
    await open(tester, 'doc_1_notes.md', '# Invented passage\n\n- squeeze\n');

    expect(placeholderSave(), findsNothing);
    expect(
      tester.widget<SelectableText>(find.byType(SelectableText)).data,
      '# Invented passage\n\n- squeeze\n',
    );
  });
}
