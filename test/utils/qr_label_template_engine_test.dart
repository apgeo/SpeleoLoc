import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/qr_label_template_engine.dart';

CavePlace _place({
  String title = 'Big Pit',
  String? description,
  String? pci,
  String? qcri,
  double? depth,
}) => CavePlace(
  uuid: Uuid.zero,
  title: title,
  description: description,
  caveUuid: Uuid.zero,
  placeCodeIdentifier: pci,
  qrCodeResourceIdentifier: qcri,
  depthInCave: depth,
  isEntrance: 0,
  isMainEntrance: 0,
);

void main() {
  group('QrLabelTemplateEngine.resolve', () {
    test('substitutes every variable', () {
      final out = QrLabelTemplateEngine.resolve(
        template:
            '@cave_title - @area_title: @place_title (@place_code_identifier / @qr_res_identifier) @depth @description',
        place: _place(
          title: 'Entrance',
          description: 'main',
          pci: 'P1',
          qcri: 'Q1',
          depth: -12.5,
        ),
        caveTitle: 'Cave A',
        areaTitle: 'Area B',
      );
      expect(out, 'Cave A - Area B: Entrance (P1 / Q1) -12.5 main');
    });

    test('formats depth with explicit sign and one decimal', () {
      expect(
        QrLabelTemplateEngine.resolve(
          template: '@depth',
          place: _place(depth: 0),
        ),
        '+0.0',
      );
      expect(
        QrLabelTemplateEngine.resolve(
          template: '@depth',
          place: _place(depth: 7),
        ),
        '+7.0',
      );
      expect(
        QrLabelTemplateEngine.resolve(
          template: 'd @depth',
          place: _place(depth: -3.27),
        ),
        'd -3.3',
      );
      expect(
        QrLabelTemplateEngine.resolve(template: '@depth', place: _place()),
        '',
      );
    });

    test('strips formatting directives from plain-text output', () {
      final out = QrLabelTemplateEngine.resolve(
        template: '#fz24#fcFF0000@place_title',
        place: _place(title: 'X'),
      );
      expect(out, 'X');
    });

    test('cleans up separators left by empty variables', () {
      // Both context strings missing -> no leading "  - " or trailing " : "
      final out = QrLabelTemplateEngine.resolve(
        template: '@cave_title - @area_title: @place_title',
        place: _place(title: 'Lone'),
      );
      expect(out, 'Lone');
    });

    test('converts literal \\n into a real newline', () {
      final out = QrLabelTemplateEngine.resolve(
        template: r'@place_title\n@description',
        place: _place(title: 'A', description: 'B'),
      );
      expect(out, 'A\nB');
    });
  });

  group('QrLabelTemplateEngine.parseSegments', () {
    test('returns one plain segment when no formatting is present', () {
      final segs = QrLabelTemplateEngine.parseSegments(
        template: '@place_title',
        place: _place(title: 'Pit'),
      );
      expect(segs, hasLength(1));
      expect(segs.single.text, 'Pit');
      expect(segs.single.fontSize, isNull);
      expect(segs.single.fontColor, isNull);
    });

    test('captures fontSize and fontColor on prefixed segments', () {
      final segs = QrLabelTemplateEngine.parseSegments(
        template: '#fz18#fcFF0000@place_title',
        place: _place(title: 'Red'),
      );
      // Engine emits one segment covering "Red" (after variable substitution)
      // with the explicit overrides parsed from the directives.
      expect(segs, isNotEmpty);
      final tagged = segs.firstWhere((s) => s.text.contains('Red'));
      expect(tagged.fontSize, 18.0);
      expect(tagged.fontColor, 'FF0000');
    });

    test(
      'never returns an empty list, even for an empty resolved template',
      () {
        final segs = QrLabelTemplateEngine.parseSegments(
          template: '',
          place: _place(),
        );
        expect(segs, hasLength(1));
        expect(segs.single.text, '');
      },
    );
  });

  group('QrLabelTemplateEngine values next to directives', () {
    // Values are data: their digits, hex letters and `#` must never extend
    // or form a directive, on either rendering path.
    test('a numeric title after #fz keeps the template font size', () {
      final segs = QrLabelTemplateEngine.parseSegments(
        template: '#fz12@place_title',
        place: _place(title: '12'),
      );
      expect(segs, hasLength(1));
      expect(segs.single.text, '12');
      expect(segs.single.fontSize, 12.0);
      expect(
        QrLabelTemplateEngine.resolve(
          template: '#fz12@place_title',
          place: _place(title: '12'),
        ),
        '12',
      );
    });

    test('a title starting with digits is not read as a font size', () {
      final segs = QrLabelTemplateEngine.parseSegments(
        template: '#fz12@place_title',
        place: _place(title: '10 Sala'),
      );
      expect(segs.single.text, '10 Sala');
      expect(segs.single.fontSize, 12.0);
    });

    test('a cave title starting with hex letters keeps its letters', () {
      final segs = QrLabelTemplateEngine.parseSegments(
        template: '#fcFF0000@cave_title',
        place: _place(),
        caveTitle: 'Cerna',
      );
      expect(segs.single.text, 'Cerna');
      expect(segs.single.fontColor, 'FF0000');
      expect(
        QrLabelTemplateEngine.resolve(
          template: '#fcFF0000@cave_title',
          place: _place(),
          caveTitle: 'Cerna',
        ),
        'Cerna',
      );
    });

    test('a # inside a title is printed', () {
      final segs = QrLabelTemplateEngine.parseSegments(
        template: '@place_title',
        place: _place(title: 'Puț #2'),
      );
      expect(segs.map((s) => s.text).join(), 'Puț #2');
      expect(
        QrLabelTemplateEngine.resolve(
          template: '#fz10@place_title',
          place: _place(title: 'Puț #fz9'),
        ),
        'Puț #fz9',
      );
    });

    test('a value is not substituted a second time', () {
      expect(
        QrLabelTemplateEngine.resolve(
          template: '@place_title',
          place: _place(title: 'x @depth', depth: 5),
        ),
        'x @depth',
      );
    });

    test('an empty variable between two separators leaves one', () {
      expect(
        QrLabelTemplateEngine.resolve(
          template: '@place_title, @description, @depth',
          place: _place(title: 'Sala', depth: 5),
        ),
        'Sala, +5.0',
      );
    });

    test('a negative depth at the start of a line keeps its minus', () {
      final place = _place(title: 'Sala', depth: -45);
      expect(
        QrLabelTemplateEngine.resolve(template: '@depth', place: place),
        '-45.0',
      );
      expect(
        QrLabelTemplateEngine.resolve(
          template: r'@place_title\n@depth',
          place: place,
        ),
        'Sala\n-45.0',
      );
      final segs = QrLabelTemplateEngine.parseSegments(
        template: r'@depth, @place_title',
        place: place,
      );
      expect(segs.single.text, '-45.0, Sala');
    });

    test('a value is printed as typed, separators and spaces included', () {
      expect(
        QrLabelTemplateEngine.resolve(
          template: '@cave_title - @place_title',
          place: _place(title: 'Sala  Mare -'),
          caveTitle: '- Cerna',
        ),
        '- Cerna - Sala  Mare -',
      );
      // The template's own separators around an empty value still go.
      expect(
        QrLabelTemplateEngine.resolve(
          template: '@cave_title -  @place_title',
          place: _place(title: 'Sala'),
        ),
        'Sala',
      );
    });

    test('the default template renders the same on both paths', () {
      final place = _place(title: 'Sala Mare', depth: 12);
      expect(
        QrLabelTemplateEngine.resolve(
          template: defaultLabelTemplate,
          place: place,
        ),
        'Sala Mare, +12.0',
      );
      final segs = QrLabelTemplateEngine.parseSegments(
        template: defaultLabelTemplate,
        place: place,
      );
      expect(segs, hasLength(1));
      expect(segs.single.text, 'Sala Mare, +12.0');
      expect(segs.single.fontSize, isNull);
      expect(segs.single.fontColor, isNull);
    });

    test('the help example splits into one styled segment per line', () {
      final segs = QrLabelTemplateEngine.parseSegments(
        template: r'#fz14@place_title\n#fz10#fc888888@depth',
        place: _place(title: 'Sala', depth: 3),
      );
      expect(segs, hasLength(2));
      expect(segs[0].text, 'Sala\n');
      expect(segs[0].fontSize, 14.0);
      expect(segs[0].fontColor, isNull);
      expect(segs[1].text, '+3.0');
      expect(segs[1].fontSize, 10.0);
      expect(segs[1].fontColor, '888888');
    });

    test('a directive with nothing after it is not printed', () {
      final segs = QrLabelTemplateEngine.parseSegments(
        template: '#fz12@place_title',
        place: _place(title: ''),
      );
      expect(segs.map((s) => s.text).join(), '');
    });
  });
}
