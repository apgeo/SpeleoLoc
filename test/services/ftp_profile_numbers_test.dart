import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile_numbers.dart';

void main() {
  test('writes JSON and reads it back', () {
    final raw = FtpProfileNumbers.encode({'a': 1764000000000, 'b': 3});
    expect(jsonDecode(raw), {'a': 1764000000000, 'b': 3});
    expect(FtpProfileNumbers.decode(raw), {'a': 1764000000000, 'b': 3});
  });

  test('reads the one-per-line format older builds wrote', () {
    expect(FtpProfileNumbers.decode('a=1764000000000\nb=3\n'), {
      'a': 1764000000000,
      'b': 3,
    });
  });

  test('nothing stored, or nothing readable, is an empty map', () {
    expect(FtpProfileNumbers.decode(null), isEmpty);
    expect(FtpProfileNumbers.decode(''), isEmpty);
    expect(FtpProfileNumbers.decode('{not json'), isEmpty);
    expect(FtpProfileNumbers.decode('[1, 2]'), isEmpty);
    expect(FtpProfileNumbers.decode('=5\nno-separator\nc=x'), isEmpty);
  });

  test('entries that are not whole numbers are skipped', () {
    expect(FtpProfileNumbers.decode('{"a": 1, "b": "2", "c": 1.5}'), {'a': 1});
  });
}
