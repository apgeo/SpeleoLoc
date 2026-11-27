import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/utils/material_locales.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final shipped =
      Directory('assets/i18n')
          .listSync()
          .map((e) => e.path.split('/').last)
          .where((name) => name.endsWith('.json'))
          .map((name) => name.substring(0, name.length - '.json'.length))
          .toList()
        ..sort();

  test('loading makes every shipped language selectable', () async {
    await LocServ.inst.load();
    expect(LocServ.inst.supportedLocales()..sort(), containsAll(shipped));
    expect(shipped, containsAll(['en', 'ro']));
    for (final code in shipped) {
      final bundle =
          jsonDecode(File('assets/i18n/$code.json').readAsStringSync())
              as Map<String, dynamic>;
      await LocServ.inst.setLocale(code);
      final anyKey = bundle.keys.first;
      expect(LocServ.inst.t(anyKey), bundle[anyKey].toString());
    }
    await LocServ.inst.setLocale('ro');
  });

  test('changing the language notifies listeners', () async {
    await LocServ.inst.load();
    var calls = 0;
    void listener() => calls++;
    LocServ.inst.addListener(listener);
    addTearDown(() => LocServ.inst.removeListener(listener));

    await LocServ.inst.setLocale('en');
    expect(calls, 1);
    await LocServ.inst.setLocale('ro');
    expect(calls, 2);
  });

  group('plural', () {
    setUp(() => LocServ.inst.load());
    tearDown(() => LocServ.inst.setLocale('ro'));

    String waiting(int n) =>
        LocServ.inst.plural('archive_decisions_waiting', n, {'count': '$n'});

    test('English says one record, two records', () async {
      await LocServ.inst.setLocale('en');
      expect(waiting(1), startsWith('1 record '));
      expect(waiting(2), startsWith('2 records '));
      expect(waiting(0), startsWith('0 records '));
    });

    test('Romanian puts "de" before the noun from twenty on', () async {
      await LocServ.inst.setLocale('ro');
      expect(waiting(1), startsWith('1 înregistrare '));
      expect(waiting(2), startsWith('2 înregistrări '));
      expect(waiting(19), startsWith('19 înregistrări '));
      expect(waiting(20), startsWith('20 de înregistrări '));
      expect(waiting(101), startsWith('101 înregistrări '));
      expect(waiting(120), startsWith('120 de înregistrări '));
      expect(waiting(0), startsWith('0 înregistrări '));
    });

    test('a form a language has no entry for falls back to the other', () {
      LocServ.inst.installStrings('ru', {
        'invented_one': 'one {n}',
        'invented_other': 'other {n}',
      });
      return LocServ.inst.setLocale('ru').then((_) {
        // Russian files 5 under "many", which this entry does not have.
        expect(LocServ.inst.plural('invented', 5, {'n': '5'}), 'other 5');
        expect(LocServ.inst.plural('invented', 1, {'n': '1'}), 'one 1');
      });
    });
  });

  group('counted messages', () {
    setUp(() => LocServ.inst.load());
    tearDown(() => LocServ.inst.setLocale('ro'));

    String caves(int n) => LocServ.inst.plural(
      'delete_selected_caves_confirm',
      n,
      {'count': '$n'},
    );
    String points(int n) =>
        LocServ.inst.plural('trip_media_result_points', n, {'n': '$n'});

    test('English names one cave and several', () async {
      await LocServ.inst.setLocale('en');
      expect(caves(1), contains('1 cave and all its data'));
      expect(caves(3), contains('3 caves and all their data'));
      expect(points(1), '1 point added');
      expect(points(2), '2 points added');
    });

    test('Romanian declines the noun and adds "de" from twenty on', () async {
      await LocServ.inst.setLocale('ro');
      expect(caves(1), contains('1 peșteră și'));
      expect(caves(2), contains('2 peșteri și'));
      expect(caves(20), contains('20 de peșteri și'));
      expect(points(1), '1 punct adăugat');
      expect(points(19), '19 puncte adăugate');
      expect(points(21), '21 de puncte adăugate');
    });

    String pending(int files, int caveCount) =>
        LocServ.inst.t('import_docs_summary_pending', {
          'files': LocServ.inst.plural('import_docs_pending_files', files, {
            'n': '$files',
          }),
          'caves': LocServ.inst.plural('import_docs_pending_caves', caveCount, {
            'n': '$caveCount',
          }),
        });

    test('the document import summary counts files and caves', () async {
      await LocServ.inst.setLocale('en');
      expect(pending(1, 1), '1 file → 1 cave');
      expect(pending(5, 2), '5 files → 2 caves');
      await LocServ.inst.setLocale('ro');
      expect(pending(1, 1), '1 fișier → 1 peșteră');
      expect(pending(3, 2), '3 fișiere → 2 peșteri');
      expect(pending(20, 20), '20 de fișiere → 20 de peșteri');
    });

    test('the other-entrance warning agrees with how many there are', () async {
      await LocServ.inst.setLocale('en');
      expect(
        LocServ.inst.plural('main_entrance_already_defined_body', 1, {
          'names': 'A',
        }),
        contains('Current main entrance: A'),
      );
      expect(
        LocServ.inst.plural('main_entrance_already_defined_body', 2, {
          'names': 'A, B',
        }),
        contains('Current main entrances: A, B'),
      );
    });
  });

  group('material locales', () {
    test('a bundle the framework knows keeps its own locale', () {
      expect(materialLocaleFor('ro'), const Locale('ro'));
      expect(materialLocaleFor('en'), const Locale('en'));
      expect(materialLocaleFor('pt_BR'), const Locale('pt', 'BR'));
    });

    test('a bundle without framework strings falls back to English', () {
      expect(materialLocaleFor('pseudo'), const Locale('en'));
    });

    test('supported locales cover every bundle and always include English', () {
      expect(materialSupportedLocales(const ['ro', 'pseudo']), const [
        Locale('en'),
        Locale('ro'),
      ]);
      expect(materialSupportedLocales(const []), const [Locale('en')]);
    });
  });
}
