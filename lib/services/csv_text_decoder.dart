import 'dart:convert';

/// The character encoding a CSV file's bytes were read with.
enum CsvTextEncoding { utf8, windows1250, latin1 }

/// Text of a CSV file together with the encoding that produced it.
class DecodedCsvText {
  const DecodedCsvText(this.text, this.encoding);

  final String text;
  final CsvTextEncoding encoding;
}

/// Decodes the bytes of a CSV file, trying UTF-8 first.
///
/// Excel on a Windows machine set up for Romanian saves "CSV (separated by
/// ;)" in Windows-1250, not UTF-8, so a file that is not valid UTF-8 is read
/// as Windows-1250. Latin-1 maps every byte, so it is the last resort for
/// files with a byte that Windows-1250 leaves undefined. The table is kept
/// here because no dependency in the project provides it.
DecodedCsvText decodeCsvBytes(List<int> bytes) {
  try {
    final text = utf8.decode(bytes);
    return DecodedCsvText(_withoutBom(text), CsvTextEncoding.utf8);
  } on FormatException {
    // Not UTF-8; fall through to the single-byte encodings.
  }
  final windows = _decodeWindows1250(bytes);
  if (windows != null) {
    return DecodedCsvText(
      _withCommaBelow(windows),
      CsvTextEncoding.windows1250,
    );
  }
  return DecodedCsvText(latin1.decode(bytes), CsvTextEncoding.latin1);
}

/// Windows-1250 has no comma-below ș/ț, so a Romanian file saved in it
/// carries the cedilla forms in their place; the names it holds mean the
/// comma-below letters the rest of the app writes.
String _withCommaBelow(String text) => text
    .replaceAll('\u015E', '\u0218')
    .replaceAll('\u015F', '\u0219')
    .replaceAll('\u0162', '\u021A')
    .replaceAll('\u0163', '\u021B');

String _withoutBom(String text) =>
    text.isNotEmpty && text.codeUnitAt(0) == 0xFEFF ? text.substring(1) : text;

/// Returns null when [bytes] contain a byte Windows-1250 does not define.
String? _decodeWindows1250(List<int> bytes) {
  final units = List<int>.filled(bytes.length, 0);
  for (var i = 0; i < bytes.length; i++) {
    final b = bytes[i];
    if (b < 0x80) {
      units[i] = b;
      continue;
    }
    final mapped = _windows1250High[b - 0x80];
    if (mapped == 0) return null;
    units[i] = mapped;
  }
  return String.fromCharCodes(units);
}

/// Windows-1250 code points for bytes 0x80..0xFF; 0 marks an undefined byte.
const List<int> _windows1250High = [
  // 0x80
  0x20AC, 0, 0x201A, 0, 0x201E, 0x2026, 0x2020, 0x2021,
  0, 0x2030, 0x0160, 0x2039, 0x015A, 0x0164, 0x017D, 0x0179,
  // 0x90
  0, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
  0, 0x2122, 0x0161, 0x203A, 0x015B, 0x0165, 0x017E, 0x017A,
  // 0xA0
  0x00A0, 0x02C7, 0x02D8, 0x0141, 0x00A4, 0x0104, 0x00A6, 0x00A7,
  0x00A8, 0x00A9, 0x015E, 0x00AB, 0x00AC, 0x00AD, 0x00AE, 0x017B,
  // 0xB0
  0x00B0, 0x00B1, 0x02DB, 0x0142, 0x00B4, 0x00B5, 0x00B6, 0x00B7,
  0x00B8, 0x0105, 0x015F, 0x00BB, 0x013D, 0x02DD, 0x013E, 0x017C,
  // 0xC0
  0x0154, 0x00C1, 0x00C2, 0x0102, 0x00C4, 0x0139, 0x0106, 0x00C7,
  0x010C, 0x00C9, 0x0118, 0x00CB, 0x011A, 0x00CD, 0x00CE, 0x010E,
  // 0xD0
  0x0110, 0x0143, 0x0147, 0x00D3, 0x00D4, 0x0150, 0x00D6, 0x00D7,
  0x0158, 0x016E, 0x00DA, 0x0170, 0x00DC, 0x00DD, 0x0162, 0x00DF,
  // 0xE0
  0x0155, 0x00E1, 0x00E2, 0x0103, 0x00E4, 0x013A, 0x0107, 0x00E7,
  0x010D, 0x00E9, 0x0119, 0x00EB, 0x011B, 0x00ED, 0x00EE, 0x010F,
  // 0xF0
  0x0111, 0x0144, 0x0148, 0x00F3, 0x00F4, 0x0151, 0x00F6, 0x00F7,
  0x0159, 0x016F, 0x00FA, 0x0171, 0x00FC, 0x00FD, 0x0163, 0x02D9,
];
