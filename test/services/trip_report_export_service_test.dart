import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/services/trip_report_export_service.dart';
import 'package:xml/xml.dart';

/// Report-template rows sync between devices, so the file name a row carries
/// must only ever reach a file inside the templates folder; and the report
/// built from a template must be a document a word processor opens as it is.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Directory docs;
  const service = TripReportExportService();

  setUp(() async {
    root = await Directory.systemTemp.createTemp('speleoloc_templates_');
    docs = Directory(p.join(root.path, 'app_flutter'));
    await docs.create();
    const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (call) async {
          if (call.method == 'getApplicationDocumentsDirectory') {
            return docs.path;
          }
          return null;
        });
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  /// A minimal ODT whose body takes appended paragraphs.
  List<int> odt() {
    final xml = utf8.encode('<office:text></office:text>');
    final archive = Archive()
      ..addFile(ArchiveFile('content.xml', xml.length, xml));
    return ZipEncoder().encode(archive)!;
  }

  test('deletes a template that sits in the templates folder', () async {
    final template = File(p.join(await service.getTemplatesDir(), 'a.odt'));
    await template.writeAsBytes(odt());

    await service.deleteTemplateFile('a.odt');

    expect(await template.exists(), isFalse);
  });

  test('never deletes a file a template name points outside the folder '
      'at', () async {
    final database = File(p.join(docs.path, 'speleo_loc.sqlite'));
    await database.writeAsString('database');
    final elsewhere = File(p.join(root.path, 'elsewhere.odt'));
    await elsewhere.writeAsString('other');

    for (final name in [
      '../speleo_loc.sqlite',
      r'..\speleo_loc.sqlite',
      elsewhere.path,
      '../../elsewhere.odt',
    ]) {
      await service.deleteTemplateFile(name);
    }

    expect(await database.exists(), isTrue);
    expect(await elsewhere.exists(), isTrue);
  });

  test('builds a report only from a template inside the folder', () async {
    await File(
      p.join(await service.getTemplatesDir(), 'a.odt'),
    ).writeAsBytes(odt());
    final outside = File(p.join(docs.path, 'outside.odt'));
    await outside.writeAsBytes(odt());

    expect(
      await service.buildReportBytes(templateFileName: 'a.odt', text: 'Hall'),
      isNotEmpty,
    );
    for (final name in ['../outside.odt', outside.path]) {
      await expectLater(
        service.buildReportBytes(templateFileName: name, text: 'Hall'),
        throwsStateError,
        reason: name,
      );
    }
  });

  group('saving at the path the save dialog returned', () {
    test('on a desktop an older report under the full name is replaced, '
        'also when the name was typed without its extension', () async {
      final stale = File(p.join(root.path, 'report.docx'));
      await stale.writeAsBytes([1, 1, 1]);

      final written = await service.savePickedReport(
        pickedPath: p.join(root.path, 'report'),
        format: 'docx',
        bytes: [2, 2],
        desktop: true,
      );

      expect(written, stale.path);
      expect(await stale.readAsBytes(), [2, 2]);
    });

    test('on a phone what the dialog already wrote is kept', () async {
      final saved = File(p.join(root.path, 'report.odt'));
      await saved.writeAsBytes([3]);

      final written = await service.savePickedReport(
        pickedPath: saved.path,
        format: 'odt',
        bytes: [4],
        desktop: false,
      );

      expect(written, saved.path);
      expect(await saved.readAsBytes(), [3]);
    });

    test('on a phone a document path the dialog returned is never written '
        'to', () async {
      // Android's dialog hands back the content URI's path, which names no
      // file this app can open, extension or not.
      for (final picked in [
        '/document/primary:x',
        '/document/primary:Download/x.docx',
      ]) {
        final written = await service.savePickedReport(
          pickedPath: picked,
          format: 'docx',
          bytes: [5],
          desktop: false,
        );
        expect(written, picked);
      }
      expect(Directory('/document').existsSync(), isFalse);
    });
  });

  group('an ODT report', () {
    const text = 'urn:oasis:names:tc:opendocument:xmlns:text:1.0';

    Future<List<XmlElement>> appendedParagraphs(String log) async {
      final xml = utf8.encode(
        '<office:text xmlns:office="urn:oasis:names:tc:opendocument:xmlns:'
        'office:1.0" xmlns:text="$text"></office:text>',
      );
      await File(p.join(await service.getTemplatesDir(), 'a.odt')).writeAsBytes(
        ZipEncoder().encode(
          Archive()..addFile(ArchiveFile('content.xml', xml.length, xml)),
        )!,
      );
      final bytes = await service.buildReportBytes(
        templateFileName: 'a.odt',
        text: log,
      );
      final content = ZipDecoder().decodeBytes(bytes).findFile('content.xml')!;
      return XmlDocument.parse(
        utf8.decode(content.content as List<int>),
      ).findAllElements('p', namespace: text).toList();
    }

    /// What a reader of the paragraph sees: `<text:s>` is its count of
    /// spaces, `<text:tab>` a tab, literal text as it is.
    String rendered(XmlElement paragraph) {
      final out = StringBuffer();
      for (final node in paragraph.children) {
        if (node is XmlElement && node.name.local == 's') {
          out.write(' ' * int.parse(node.getAttribute('c', namespace: text)!));
        } else if (node is XmlElement && node.name.local == 'tab') {
          out.write('\t');
        } else {
          out.write(node.value ?? '');
        }
      }
      return out.toString();
    }

    test('keeps the indentation of a log line', () async {
      final paragraphs = await appendedParagraphs(
        '  indented\n    deeper  line\n\tTab\there\nplain text',
      );

      expect(paragraphs.map(rendered), [
        '  indented',
        '    deeper  line',
        '\tTab\there',
        'plain text',
      ]);
      // A single leading space has to be a space element too, or ODF drops it.
      expect(
        (await appendedParagraphs(' x')).single.children.first,
        isA<XmlElement>(),
      );
      // Spaces must not be left as raw runs in the text.
      for (final paragraph in paragraphs) {
        for (final node in paragraph.children.whereType<XmlText>()) {
          expect(node.value, isNot(contains('  ')));
          expect(node.value, isNot(contains('\t')));
        }
      }
    });

    test('a single space between words stays literal', () async {
      final paragraph = (await appendedParagraphs('a b & c')).single;

      expect(paragraph.children, hasLength(1));
      expect(paragraph.innerText, 'a b & c');
    });
  });

  group('a DOCX report', () {
    const w = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main';

    /// A DOCX whose body ends, as every Word-saved one does, with the
    /// section properties; its first paragraph closes a section of its own.
    List<int> docx({
      String tail =
          '<w:sectPr><w:pgSz w:w="11906" w:h="16838"/>'
          '<w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440"/>'
          '</w:sectPr>',
    }) {
      final xml = utf8.encode(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<w:document xmlns:w="$w"><w:body>'
        '<w:p><w:pPr><w:sectPr><w:pgSz w:w="11906" w:h="16838"/></w:sectPr>'
        '</w:pPr><w:r><w:t>Cover</w:t></w:r></w:p>'
        '<w:p><w:r><w:t>Template text</w:t></w:r></w:p>'
        '$tail</w:body></w:document>',
      );
      final archive = Archive()
        ..addFile(ArchiveFile('word/document.xml', xml.length, xml));
      return ZipEncoder().encode(archive)!;
    }

    Future<XmlElement> builtBody(String text, {String? tail}) async {
      await File(
        p.join(await service.getTemplatesDir(), 'a.docx'),
      ).writeAsBytes(tail == null ? docx() : docx(tail: tail));
      final bytes = await service.buildReportBytes(
        templateFileName: 'a.docx',
        text: text,
      );
      final document = ZipDecoder()
          .decodeBytes(bytes)
          .findFile('word/document.xml')!;
      return XmlDocument.parse(
        utf8.decode(document.content as List<int>),
      ).findAllElements('body', namespace: w).single;
    }

    test('keeps the section properties as the body\'s last child', () async {
      final body = await builtBody('Hall\nSump');

      final children = body.childElements.toList();
      expect(children.last.name.local, 'sectPr');
      final texts = [
        for (final para in children.where((e) => e.name.local == 'p'))
          para
              .findAllElements('t', namespace: w)
              .map((t) => t.innerText)
              .join(),
      ];
      expect(texts, ['Cover', 'Template text', 'Hall', 'Sump']);
    });

    test('an empty section properties element stays last', () async {
      final body = await builtBody('Hall', tail: '<w:sectPr/>');

      final children = body.childElements.toList();
      expect(children.last.name.local, 'sectPr');
      expect(children[children.length - 2].innerText, 'Hall');
    });

    test(
      'a template without section properties gets the lines at the end',
      () async {
        final body = await builtBody('Hall\nSump', tail: '');

        final texts = [
          for (final para in body.childElements)
            para
                .findAllElements('t', namespace: w)
                .map((t) => t.innerText)
                .join(),
        ];
        expect(texts, ['Cover', 'Template text', 'Hall', 'Sump']);
      },
    );

    test('keeps the spaces a log line starts with', () async {
      final body = await builtBody('  indented line');

      final appended = body
          .findAllElements('t', namespace: w)
          .singleWhere((t) => t.innerText.contains('indented'));
      expect(appended.innerText, '  indented line');
      expect(appended.getAttribute('xml:space'), 'preserve');
    });
  });
}
