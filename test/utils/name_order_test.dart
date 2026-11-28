import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/utils/name_order.dart';

List<String> _sorted(List<String> names) => [...names]..sort(compareNames);

void main() {
  group('compareNames', () {
    test('orders the Romanian alphabet', () {
      const alphabet = [
        'a', 'ă', 'â', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i', 'î', 'j', //
        'k', 'l', 'm', 'n', 'o', 'p', 'q', 'r', 's', 'ș', 't', 'ț', 'u',
        'v', 'w', 'x', 'y', 'z',
      ];
      expect(_sorted([...alphabet].reversed.toList()), alphabet);
    });

    test('puts Romanian letters inside the alphabet, not after z', () {
      expect(
        _sorted(['Zănoaga', 'Șura', 'Peștera', 'Țarina', 'Albă', 'Ștefan']),
        ['Albă', 'Peștera', 'Ștefan', 'Șura', 'Țarina', 'Zănoaga'],
      );
      expect(compareNames('Șura', 'Zănoaga'), lessThan(0));
      expect(compareNames('Țarina', 'Ursu'), lessThan(0));
      expect(compareNames('Ținutul', 'Tunel'), greaterThan(0));
    });

    test('compares letter by letter, so ă comes after a but before b', () {
      expect(compareNames('Ab', 'Ăa'), lessThan(0));
      expect(compareNames('Ăa', 'Bb'), lessThan(0));
      expect(compareNames('Câmp', 'Cămin'), greaterThan(0));
      expect(compareNames('Cămin', 'Cb'), lessThan(0));
      expect(compareNames('Sa', 'Șa'), lessThan(0));
      expect(compareNames('Șa', 'Ta'), lessThan(0));
      expect(compareNames('Ia', 'Îa'), lessThan(0));
      expect(compareNames('Îa', 'Ja'), lessThan(0));
    });

    test('ignores case, including on Romanian capitals', () {
      expect(compareNames('șura', 'ȘURA'), 0);
      expect(compareNames('Ăla', 'ăla'), 0);
      expect(compareNames('abc', 'ABD'), lessThan(0));
    });

    test('reads the cedilla forms as the comma-below letters', () {
      expect(compareNames('şura', 'șura'), 0);
      expect(compareNames('Ţara', 'țara'), 0);
      expect(compareNames('Peştera', 'Pestera'), greaterThan(0));
      expect(compareNames('Peştera', 'Pet'), lessThan(0));
      expect(compareNames('şa', 'Ta'), lessThan(0));
      expect(compareNames('ţa', 'Ua'), lessThan(0));
    });

    test('folds other accents to the base letter', () {
      expect(compareNames('Élan', 'Eman'), lessThan(0));
      expect(compareNames('Élan', 'Ebon'), greaterThan(0));
      expect(compareNames('Öz', 'Pa'), lessThan(0));
      expect(compareNames('Çay', 'Da'), lessThan(0));
      expect(compareNames('Žabka', 'Zb'), lessThan(0));
      expect(compareNames('Straße', 'Strasse'), greaterThan(0));
      expect(compareNames('Straße', 'Strast'), lessThan(0));
    });

    test('keeps names that differ only by an accent in a stable order', () {
      expect(compareNames('Ele', 'Éle'), isNot(0));
      expect(compareNames('Ele', 'Éle'), -compareNames('Éle', 'Ele'));
    });

    test('keeps digits and punctuation ahead of letters', () {
      expect(_sorted(['Alpha', '1 Alpha', '-x', 'Ăsta']), [
        '-x',
        '1 Alpha',
        'Alpha',
        'Ăsta',
      ]);
    });

    test('does not order numbers naturally', () {
      expect(compareNames('Sala 10', 'Sala 2'), lessThan(0));
      expect(_sorted(['P10', 'P9', 'P1']), ['P1', 'P10', 'P9']);
    });

    test('shorter prefix sorts first, and the empty name first of all', () {
      expect(compareNames('Peș', 'Peștera'), lessThan(0));
      expect(compareNames('', 'a'), lessThan(0));
      expect(compareNames('', ''), 0);
    });

    test('is antisymmetric and transitive over a mixed table', () {
      const names = [
        'Zănoaga',
        'Șura',
        'sura',
        'Ţara',
        'Țara',
        'țară',
        'Ăla',
        'Âlb',
        'Îngust',
        'Ingust',
        'Éclat',
        'Eclat',
        'cave 1',
        'Cave 10',
        'cave 2',
        '',
        'Ștefan',
        'Straße',
        'Strasse',
      ];
      for (final a in names) {
        for (final b in names) {
          expect(
            compareNames(a, b).sign,
            -compareNames(b, a).sign,
            reason: '"$a" vs "$b"',
          );
          for (final c in names) {
            if (compareNames(a, b) <= 0 && compareNames(b, c) <= 0) {
              expect(
                compareNames(a, c),
                lessThanOrEqualTo(0),
                reason: '"$a" <= "$b" <= "$c"',
              );
            }
          }
        }
      }
    });
  });

  group('nameGroupKey', () {
    test('ş and ș, and any letter case, share one header', () {
      expect(nameGroupKey('Şura'), 'Ș');
      expect(nameGroupKey('Șura'), 'Ș');
      expect(nameGroupKey('șura'), 'Ș');
      expect(nameGroupKey('ţară'), 'Ț');
      expect(nameGroupKey('Țară'), 'Ț');
    });

    test('other accents read as the base letter, Romanian ones do not', () {
      expect(nameGroupKey('Élan'), 'E');
      expect(nameGroupKey('Straße'), 'S');
      expect(nameGroupKey('Ăsta'), 'Ă');
      expect(nameGroupKey('Înalt'), 'Î');
      expect(nameGroupKey('âlva'), 'Â');
    });

    test('leading space is ignored and an empty name has no header', () {
      expect(nameGroupKey('  peștera'), 'P');
      expect(nameGroupKey(''), '');
      expect(nameGroupKey('   '), '');
      expect(nameGroupKey('7 izvoare'), '7');
    });

    test('the headers of a sorted list follow the alphabet, each once', () {
      final sorted = _sorted(<String>[
        'Zid', 'Şura', 'Sala', 'Țevi', 'șanț', 'Șura', 'Tabără', 'Ana', //
        'Ățar', 'Șoim',
      ]);
      final headers = <String>[];
      for (final name in sorted) {
        final key = nameGroupKey(name);
        if (headers.isEmpty || headers.last != key) headers.add(key);
      }
      expect(headers, <String>['A', 'Ă', 'S', 'Ș', 'T', 'Ț', 'Z']);
    });
  });
}
