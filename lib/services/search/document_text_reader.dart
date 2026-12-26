import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;
import 'package:speleoloc/services/csv_text_decoder.dart';

/// A document's file holds something no reader can take text from.
class UnreadableDocumentException implements Exception {
  const UnreadableDocumentException(this.message);

  final String message;

  @override
  String toString() => 'UnreadableDocumentException: $message';
}

/// A document's text: a page per entry when [paged], one entry otherwise.
typedef DocumentText = ({List<String> pages, bool paged});

/// Takes the text out of the document formats that hold any.
class DocumentTextReader {
  const DocumentTextReader({required this.readPdf});

  final Future<List<String>> Function(File file) readPdf;

  /// Past this only the beginning of a plain text file is read; a log or a
  /// point cloud saved as text can run to hundreds of megabytes.
  static const maxTextBytes = 4 << 20;

  static const _plain = {'.txt', '.md', '.csv'};

  static bool canRead(String fileName) {
    final extension = p.extension(fileName).toLowerCase();
    return extension == '.pdf' ||
        extension == '.qldoc' ||
        _plain.contains(extension);
  }

  Future<DocumentText> read(File file) async {
    switch (p.extension(file.path).toLowerCase()) {
      case '.pdf':
        return (pages: await readPdf(file), paged: true);
      case '.qldoc':
        return (pages: [_richText(await file.readAsString())], paged: false);
      default:
        return (pages: [await _plainText(file)], paged: false);
    }
  }

  Future<String> _plainText(File file) async {
    final source = await file.open();
    try {
      final total = await source.length();
      var bytes = await source.read(math.min(total, maxTextBytes));
      if (bytes.length < total) {
        // Cut at a line's end: half a character at the end would make the
        // whole text look like another encoding.
        final lineEnd = bytes.lastIndexOf(0x0A);
        if (lineEnd > 0) bytes = bytes.sublist(0, lineEnd);
      }
      return decodeCsvBytes(bytes).text;
    } finally {
      await source.close();
    }
  }

  /// The text of a rich-text document, which is stored as a list of edits.
  String _richText(String source) {
    final Object? edits;
    try {
      edits = jsonDecode(source);
    } on FormatException catch (e) {
      throw UnreadableDocumentException('$e');
    }
    if (edits is! List) {
      throw const UnreadableDocumentException('not a list of edits');
    }
    return [
      for (final edit in edits)
        if (edit case {'insert': final String text}) text,
    ].join();
  }
}
