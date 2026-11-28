import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/csv_text_decoder.dart';
import 'package:speleoloc/services/csv_text_parser.dart';

void main() {
  // Windows-1250 bytes of "Peștera Ursului;Intrarea mică;Țicleni;Pârâul":
  // ș is 0xBA, ț/Ț are 0xFE/0xDE, ă is 0xE3, î is 0xEE, â is 0xE2 (Excel
  // writes the cedilla forms, which is all Windows-1250 has).
  final cp1250 = <int>[
    ...ascii.encode('Pe'),
    0xBA,
    ...ascii.encode('tera Ursului;Intrarea mic'),
    0xE3,
    ...ascii.encode(';'),
    0xDE,
    ...ascii.encode('icleni;P'),
    0xE2,
    ...ascii.encode('r'),
    0xE2,
    ...ascii.encode('ul;'),
    0xEE,
    ...ascii.encode('nchis\r\n'),
  ];

  test('valid UTF-8 is decoded as UTF-8, without a byte order mark', () {
    final bytes = [0xEF, 0xBB, 0xBF, ...utf8.encode('Peștera;Țicleni')];
    final decoded = decodeCsvBytes(bytes);
    expect(decoded.encoding, CsvTextEncoding.utf8);
    expect(decoded.text, 'Peștera;Țicleni');
  });

  test(
    'Windows-1250 bytes with Romanian letters decode to the right names',
    () {
      final decoded = decodeCsvBytes(cp1250);
      expect(decoded.encoding, CsvTextEncoding.windows1250);
      // Windows-1250 carries ş/ţ with a cedilla, not the comma-below forms.
      expect(
        decoded.text,
        'Peştera Ursului;Intrarea mică;Ţicleni;Pârâul;'
        'închis\r\n',
      );
    },
  );

  test('decoded Windows-1250 text parses into the right cells', () {
    final rows = parseCsvText(decodeCsvBytes(cp1250).text);
    expect(rows.single, [
      'Peştera Ursului',
      'Intrarea mică',
      'Ţicleni',
      'Pârâul',
      'închis',
    ]);
  });

  test('a byte Windows-1250 leaves undefined falls back to Latin-1', () {
    // 0x81 is invalid UTF-8 and undefined in Windows-1250.
    final decoded = decodeCsvBytes([0x61, 0x81, 0xE9]);
    expect(decoded.encoding, CsvTextEncoding.latin1);
    expect(decoded.text, 'a\u0081é');
  });

  test(
    'every Windows-1250 byte pair maps to a distinct letter where defined',
    () {
      final all = [for (var b = 0x80; b <= 0xFF; b++) b];
      final decoded = decodeCsvBytes(
        all.where((b) => ![0x81, 0x83, 0x88, 0x90, 0x98].contains(b)).toList(),
      );
      expect(decoded.encoding, CsvTextEncoding.windows1250);
      expect(decoded.text.runes.toSet().length, decoded.text.runes.length);
    },
  );
}
