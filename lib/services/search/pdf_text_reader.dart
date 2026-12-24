import 'dart:io';

import 'package:pdfrx/pdfrx.dart'
    show PdfDocument, PdfException, pdfrxFlutterInitialize;
import 'package:speleoloc/services/search/document_text_reader.dart';

/// Reads the text of each page of a PDF.
///
/// Throws [UnreadableDocumentException] for a file that is damaged or locked
/// with a password; any other failure is not about the file.
Future<List<String>> readPdfText(File file) async {
  await pdfrxFlutterInitialize();
  try {
    final document = await PdfDocument.openFile(file.path);
    try {
      return [
        for (final page in document.pages)
          joinBrokenWords((await page.loadText())?.fullText ?? ''),
      ];
    } finally {
      await document.dispose();
    }
  } on PdfException catch (e) {
    throw UnreadableDocumentException('$e');
  }
}

/// Joins words split over the end of a line, which would otherwise be found
/// only by their halves.
String joinBrokenWords(String text) => text
    // How PDFium reports a hyphen it knows to be a line break's.
    .replaceAll(RegExp('[\u0002\u00AD\uFFFE]\\s*'), '')
    .replaceAllMapped(
      RegExp(r'(\p{L})-[ \t]*\r?\n\s*(\p{Ll})', unicode: true),
      (m) => '${m[1]}${m[2]}',
    );
