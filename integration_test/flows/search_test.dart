import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/documents/viewers/documentation_file_viewer.dart';
import 'package:speleoloc/screens/search/search_result_tile.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';

import '../support/flow.dart';

const _title = 'Flow Guide Foxtrot';

/// A word inside a PDF, typed without its diacritics, finds the document,
/// and tapping it shows the PDF on the page that holds the word. This is
/// what proves the index file, the full-text extension and the PDF library
/// on the platform itself.
///
/// Writes a document, so it runs against the invented dataset only.
void main() {
  flow('deep_search', (driver) async {
    final tester = driver.tester;
    String t(String key) => LocServ.inst.t(key);
    await driver.launch();
    await tester.runAsync(_addGuide);

    final open = find.byTooltip(t('search'));
    await driver.pumpUntil(
      () => open.evaluate().isNotEmpty,
      reason: 'the home screen to show its buttons',
      timeout: const Duration(seconds: 30),
    );
    await tester.tap(open.first);
    await driver.settle();
    await tester.enterText(find.byType(TextField).first, 'stalagmitei');
    final result = find.widgetWithText(SearchResultTile, _title);
    await driver.pumpUntil(
      () => result.evaluate().isNotEmpty,
      reason: 'the text inside the PDF to be found',
      timeout: const Duration(seconds: 60),
    );
    await driver.settle();
    await driver.shoot('40_search_results');

    await tester.tap(result);
    await driver.pumpUntil(
      () => find.byType(PdfViewer).evaluate().isNotEmpty,
      reason: 'the PDF to open',
      timeout: const Duration(seconds: 20),
    );
    await driver.settle();
    await tester.pump(const Duration(seconds: 2));
    expect(find.text(t('pdf_open_failed')), findsNothing);
    expect(
      tester
          .widget<DocumentationFileViewer>(find.byType(DocumentationFileViewer))
          .initialPage,
      2,
    );
    await driver.shoot('41_search_pdf_page');
    expect(tester.takeException(), isNull);
  }, inventedOnly: true);
}

Future<void> _addGuide() async {
  final font = pw.Font.ttf(
    await rootBundle.load('assets/fonts/Roboto-Regular.ttf'),
  );
  final document = pw.Document();
  for (final text in [
    'Pagina unu: drumul până la intrare.',
    'Pagina doi: în spatele Stalagmitei Înalte se coboară pe coardă.',
    'Pagina trei: ieșirea.',
  ]) {
    document.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a5,
        build: (_) => pw.Text(text, style: pw.TextStyle(font: font)),
      ),
    );
  }
  final bytes = await document.save();
  final folder = await getApplicationDocumentsDirectory();
  await File('${folder.path}/flow_guide_foxtrot.pdf').writeAsBytes(bytes);
  final db = rootContainer.read(appDatabaseProvider);
  await db
      .into(db.documentationFiles)
      .insert(
        DocumentationFilesCompanion.insert(
          uuid: Uuid.v7(),
          title: _title,
          fileName: 'flow_guide_foxtrot.pdf',
          fileSize: bytes.length,
          fileType: 'text_document',
        ),
      );
}
