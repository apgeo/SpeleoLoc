import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/utils/untrusted_text.dart';

void main() {
  final cases = <String, (String, String)>{
    'plain code unchanged': ('RO-CLB-001', 'RO-CLB-001'),
    'empty stays empty': ('', ''),
    'non-ASCII unchanged': ('Peștera Urșilor', 'Peștera Urșilor'),
    'control characters replaced': (
      'A\u0000B\nC\u001b',
      'A\uFFFDB\uFFFDC\uFFFD',
    ),
    'C1 and DEL replaced': ('\u0085\u007f', '\uFFFD\uFFFD'),
    'bidi override replaced': ('abc\u202Eexe.txt', 'abc\uFFFDexe.txt'),
    'bidi isolate replaced': ('\u2066x\u2069', '\uFFFDx\uFFFD'),
    'line separator replaced': ('a\u2028b', 'a\uFFFDb'),
  };
  for (final MapEntry(key: name, value: (input, out)) in cases.entries) {
    test(name, () => expect(UntrustedText.forDisplay(input), out));
  }

  test('exactly the limit is not cut', () {
    final s = 'a' * UntrustedText.defaultMaxRunes;
    expect(UntrustedText.forDisplay(s), s);
  });

  test('longer input is cut and ends with an ellipsis', () {
    final out = UntrustedText.forDisplay('a' * 100000);
    expect(out, '${'a' * UntrustedText.defaultMaxRunes}…');
  });

  test('a cut never splits a surrogate pair', () {
    // U+1F600 is two UTF-16 code units.
    final out = UntrustedText.forDisplay('😀' * 10, maxRunes: 3);
    expect(out, '😀😀😀…');
  });
}
