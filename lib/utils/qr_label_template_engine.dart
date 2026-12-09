import 'package:speleoloc/data/source/database/app_database.dart';

/// Segment of a rendered label: text content with optional font size/color overrides.
class LabelSegment {
  final String text;
  final double? fontSize;
  final String? fontColor; // hex string e.g. "FF0000"

  const LabelSegment({required this.text, this.fontSize, this.fontColor});
}

/// Parses a label template string and resolves variables against a [CavePlace]
/// and optional cave/area context.
///
/// Template variables:
///   @place_title, @description, @cave_title, @area_title,
///   @place_code_identifier (PCI), @qr_res_identifier (QCRI), @depth
///
/// Formatting prefixes (applied per variable or free text):
///   #fz<number>  — font size
///   #fc<color>   — font color (hex, e.g. FF0000)
///
/// Line breaks: \n or literal backslash-n in template
///
/// The template is tokenised before any value is substituted: a place's
/// title or depth is data, so digits, hex letters or a `#` inside it must
/// never be read as part of a directive.
class QrLabelTemplateEngine {
  static const _variables = [
    'place_title',
    'description',
    'cave_title',
    'area_title',
    'place_code_identifier',
    'qr_res_identifier',
    'depth',
  ];

  static final _directive = RegExp(r'#fz(\d+)|#fc([0-9a-fA-F]+)');
  static final _whitespace = RegExp(r'\s');
  static const _separators = ',-|:';

  /// Resolve the template to a single plain-text string (for simple rendering).
  static String resolve({
    required String template,
    required CavePlace place,
    String? caveTitle,
    String? areaTitle,
  }) {
    final units = _render(template, place, caveTitle, areaTitle);
    return units.map((u) => u.char).join();
  }

  /// Parse template into segments with formatting info (for PDF rendering).
  static List<LabelSegment> parseSegments({
    required String template,
    required CavePlace place,
    String? caveTitle,
    String? areaTitle,
  }) {
    final units = _render(template, place, caveTitle, areaTitle);
    final segments = <LabelSegment>[];
    var start = 0;
    while (start < units.length) {
      final style = units[start].style;
      var end = start;
      final text = StringBuffer();
      while (end < units.length && identical(units[end].style, style)) {
        text.write(units[end].char);
        end++;
      }
      segments.add(
        LabelSegment(
          text: text.toString(),
          fontSize: style.fontSize,
          fontColor: style.fontColor,
        ),
      );
      start = end;
    }
    if (segments.isEmpty) segments.add(const LabelSegment(text: ''));
    return segments;
  }

  static List<_Unit> _render(
    String template,
    CavePlace place,
    String? caveTitle,
    String? areaTitle,
  ) {
    final values = <String, String>{
      'place_title': place.title,
      'description': place.description ?? '',
      'cave_title': caveTitle ?? '',
      'area_title': areaTitle ?? '',
      'place_code_identifier': place.placeCodeIdentifier ?? '',
      'qr_res_identifier': place.qrCodeResourceIdentifier ?? '',
      'depth': _formatDepth(place.depthInCave),
    };
    return _cleanupResolved(_tokenise(template, values));
  }

  /// Splits [template] into literal characters, substituted values and
  /// formatting directives. Each unbroken run of directives opens a new
  /// style that carries only that run's settings, up to the next run.
  static List<_Unit> _tokenise(String template, Map<String, String> values) {
    final units = <_Unit>[];
    var style = const _Style();
    var inDirectiveRun = false;
    var i = 0;
    while (i < template.length) {
      if (template.startsWith(r'\n', i)) {
        units.add(_Unit('\n', style, fromValue: false));
        inDirectiveRun = false;
        i += 2;
        continue;
      }
      final ch = template[i];
      if (ch == '#') {
        final m = _directive.matchAsPrefix(template, i);
        if (m != null) {
          final base = inDirectiveRun ? style : const _Style();
          style = m.group(1) != null
              ? _Style(
                  fontSize: double.tryParse(m.group(1)!),
                  fontColor: base.fontColor,
                )
              : _Style(fontSize: base.fontSize, fontColor: m.group(2));
          inDirectiveRun = true;
          i = m.end;
          continue;
        }
      } else if (ch == '@') {
        final name = _variables
            .where((v) => template.startsWith(v, i + 1))
            .firstOrNull;
        if (name != null) {
          final value = values[name]!;
          for (final c in value.split('')) {
            units.add(_Unit(c, style, fromValue: true));
          }
          inDirectiveRun = false;
          i += 1 + name.length;
          continue;
        }
      }
      units.add(_Unit(ch, style, fromValue: false));
      inDirectiveRun = false;
      i++;
    }
    return units;
  }

  /// Cleans up resolved text: collapses duplicate separators left behind
  /// when variables resolve to empty, trims separators at line boundaries,
  /// and removes blank lines. Only the template's own separators are
  /// touched: a value is printed as it is, so the minus of a negative depth
  /// at the start of a line survives.
  static List<_Unit> _cleanupResolved(List<_Unit> units) {
    final lines = <List<_Unit>>[[]];
    final breaks = <_Unit>[];
    for (final u in units) {
      if (u.char == '\n') {
        breaks.add(u);
        lines.add([]);
      } else {
        lines.last.add(u);
      }
    }
    final out = <_Unit>[];
    for (var n = 0; n < lines.length; n++) {
      final line = _cleanLine(lines[n]);
      if (line.isEmpty) continue;
      if (out.isNotEmpty) out.add(breaks[n - 1]);
      out.addAll(line);
    }
    return out;
  }

  static List<_Unit> _cleanLine(List<_Unit> line) {
    // Collapse a separator repeated with only whitespace between (what an
    // empty variable between two ", " leaves) into a single occurrence.
    final collapsed = <_Unit>[];
    for (var i = 0; i < line.length; i++) {
      final u = line[i];
      collapsed.add(u);
      if (!_isSeparator(u)) continue;
      var j = i + 1;
      while (true) {
        var k = j;
        while (k < line.length && _isSpace(line[k]) && !line[k].fromValue) {
          k++;
        }
        if (k < line.length &&
            _isSeparator(line[k]) &&
            line[k].char == u.char) {
          j = k + 1;
        } else {
          break;
        }
      }
      i = j - 1;
    }

    // Spaces inside a value are kept; a template space next to another
    // space is the one dropped.
    final spaced = <_Unit>[];
    for (var i = 0; i < collapsed.length; i++) {
      final u = collapsed[i];
      if (u.char == ' ' &&
          !u.fromValue &&
          ((spaced.isNotEmpty && spaced.last.char == ' ') ||
              (i + 1 < collapsed.length && collapsed[i + 1].char == ' '))) {
        continue;
      }
      spaced.add(u);
    }

    var start = 0;
    var end = spaced.length;
    while (start < end && _isTrimmable(spaced[start])) {
      start++;
    }
    while (end > start && _isTrimmable(spaced[end - 1])) {
      end--;
    }
    return spaced.sublist(start, end);
  }

  static bool _isSeparator(_Unit u) =>
      !u.fromValue && _separators.contains(u.char);

  static bool _isSpace(_Unit u) => _whitespace.hasMatch(u.char);

  static bool _isTrimmable(_Unit u) => _isSpace(u) || _isSeparator(u);

  /// Formats depth_in_cave always with sign (+ or -)
  static String _formatDepth(double? depth) {
    if (depth == null) return '';
    final sign = depth >= 0 ? '+' : '';
    // Remove trailing zeros from decimal
    final formatted = depth.toStringAsFixed(1);
    return '$sign$formatted';
  }
}

class _Style {
  final double? fontSize;
  final String? fontColor;

  const _Style({this.fontSize, this.fontColor});
}

/// One UTF-16 code unit of the rendered label, tagged with the style it is
/// drawn in and whether it came from a substituted value or the template.
class _Unit {
  final String char;
  final _Style style;
  final bool fromValue;

  const _Unit(this.char, this.style, {required this.fromValue});
}
