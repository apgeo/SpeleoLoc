import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/utils/decimal_text.dart';

void main() {
  test('a decimal comma or point reads the same', () {
    expect(parseDecimalText('10,5'), 10.5);
    expect(parseDecimalText(' 10.5 '), 10.5);
    expect(parseDecimalText('-1,25'), -1.25);
    expect(parseDecimalText('12'), 12);
  });

  test('empty, garbage and non-finite input give null', () {
    expect(parseDecimalText(''), isNull);
    expect(parseDecimalText('  '), isNull);
    expect(parseDecimalText('1,2,3'), isNull);
    expect(parseDecimalText('1 5'), isNull);
    expect(parseDecimalText('NaN'), isNull);
    expect(parseDecimalText('Infinity'), isNull);
  });
}
