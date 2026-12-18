import 'dart:convert';
import 'dart:io';

import 'package:speleoloc/material.dart';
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

    String count(String key, int n, [Map<String, String> extra = const {}]) =>
        LocServ.inst.plural(key, n, {'count': '$n', ...extra});

    test(
      'counts that used to be glued onto a noun agree with the number',
      () async {
        await LocServ.inst.setLocale('en');
        expect(count('import_docs_files_count', 1), '1 file');
        expect(count('import_docs_files_count', 3), '3 files');
        expect(count('transfer_import_done', 1), 'Imported 1 place');
        expect(count('transfer_import_skipped', 2), '2 duplicates skipped');
        expect(count('model_map_unmapped', 4), 'Map the 4 unmapped places');
        expect(count('qr_range_skipped', 2), '2 already recorded, skipped');
        expect(count('sync_import_files', 1), '1 file');
        expect(
          count('trip_installation_hidden', 1, {'installation': 'X'}),
          '1 trip from X hidden',
        );

        await LocServ.inst.setLocale('ro');
        expect(count('import_docs_files_count', 1), '1 fișier');
        expect(count('import_docs_files_count', 3), '3 fișiere');
        expect(count('import_docs_files_count', 20), '20 de fișiere');
        expect(count('transfer_import_done', 20), '20 de puncte importate');
        expect(count('transfer_import_skipped', 1), '1 duplicat omis');
        expect(count('model_map_unmapped', 1), 'Asociază punctul neasociat');
        expect(
          count('model_map_unmapped', 22),
          'Asociază cele 22 de puncte neasociate',
        );
        expect(count('qr_range_skipped', 2), '2 deja înregistrate, omise');
        expect(count('sync_import_files', 0), '0 fișiere');
        expect(
          count('trip_installation_hidden', 21, {'installation': 'X'}),
          '21 de ture de pe X ascunse',
        );
      },
    );

    test('SilexGIS counts agree with the number in both languages', () async {
      await LocServ.inst.setLocale('en');
      expect(count('silexgis_files_wifi', 1), '1 waits for Wi-Fi');
      expect(count('silexgis_files_wifi', 2), '2 wait for Wi-Fi');
      expect(count('silexgis_unresolved', 1), '1 row could not be stored');
      expect(count('silexgis_unresolved', 5), '5 rows could not be stored');

      await LocServ.inst.setLocale('ro');
      String rows(int n) => count('silexgis_unresolved', n);
      expect(rows(1), '1 rând nu a putut fi salvat');
      expect(rows(2), '2 rânduri nu au putut fi salvate');
      expect(rows(19), '19 rânduri nu au putut fi salvate');
      expect(rows(20), '20 de rânduri nu au putut fi salvate');
      expect(rows(21), '21 de rânduri nu au putut fi salvate');
      expect(
        count('silexgis_files_missing', 1),
        '1 nu mai este pe acest dispozitiv',
      );
      expect(
        count('silexgis_files_missing', 2),
        '2 nu mai sunt pe acest dispozitiv',
      );
      expect(
        count('silexgis_files_waiting', 20),
        '20 de fotografii și documente nu au fost trimise',
      );
    });

    test('Ruuvi and beacon counts agree with the number', () async {
      String samples(int n) =>
          LocServ.inst.plural('ruuvi_download_downloading', n, {'n': '$n'});
      await LocServ.inst.setLocale('en');
      expect(samples(1), 'Downloading… 1 sample');
      expect(samples(2), 'Downloading… 2 samples');

      await LocServ.inst.setLocale('ro');
      expect(samples(1), 'Se descarcă… 1 mostră');
      expect(samples(2), 'Se descarcă… 2 mostre');
      expect(samples(19), 'Se descarcă… 19 mostre');
      expect(samples(20), 'Se descarcă… 20 de mostre');
      expect(samples(21), 'Se descarcă… 21 de mostre');
      expect(
        LocServ.inst.plural('beacon_lab_log_exported', 20, {'n': '20'}),
        'Jurnal de captură exportat (20 de linii)',
      );
    });

    test('trip counts agree with the number', () async {
      await LocServ.inst.setLocale('en');
      expect(count('trip_status_points', 1), '1 point');
      expect(count('trip_status_points', 2), '2 points');
      expect(count('trip_points_short', 1), '1 pt');
      expect(count('trip_points_short', 3), '3 pts');

      await LocServ.inst.setLocale('ro');
      expect(count('trip_status_points', 1), '1 punct');
      expect(count('trip_status_points', 20), 'Puncte: 20');
      String duplicates(int n) =>
          LocServ.inst.plural('trip_media_result_duplicates', n, {'n': '$n'});
      expect(duplicates(1), '1 deja înregistrat');
      expect(duplicates(2), '2 deja înregistrate');
      expect(duplicates(19), '19 deja înregistrate');
      expect(duplicates(21), '21 deja înregistrate');
    });

    test('the station search hint and the next-place tooltip agree', () async {
      await LocServ.inst.setLocale('en');
      expect(count('model_search_station_hint', 1), 'Name of the station');
      expect(
        count('model_search_station_hint', 5),
        'Name of one of 5 stations',
      );

      await LocServ.inst.setLocale('ro');
      expect(count('model_search_station_hint', 1), 'Numele stației');
      expect(
        count('model_search_station_hint', 19),
        'Numele uneia din cele 19 stații',
      );
      expect(
        count('model_search_station_hint', 20),
        'Numele uneia din cele 20 de stații',
      );
      expect(
        count('next_undefined_place_count', 1),
        'Următorul loc fără coordonate (1 rămas)',
      );
      expect(
        count('next_undefined_place_count', 21),
        'Următorul loc fără coordonate (21 rămase)',
      );
    });

    test('a message that names a column keeps its word order', () async {
      await LocServ.inst.setLocale('ro');
      expect(
        LocServ.inst.t('csv_column_required', {'column': 'Latitudine'}),
        'Selectează o coloană pentru Latitudine.',
      );
      await LocServ.inst.setLocale('en');
      expect(
        LocServ.inst.t('csv_column_required', {'column': 'Latitude'}),
        'Select a column for Latitude.',
      );
    });

    test('the server document estimate agrees with its file count', () async {
      String estimate(String key, int files) => LocServ.inst.plural(
        key,
        files,
        {'files': '$files', 'size': '1 MB', 'unknown': '1'},
      );
      await LocServ.inst.setLocale('en');
      expect(estimate('silexgis_docs_estimate', 1), '1 file, 1 MB');
      expect(estimate('silexgis_docs_estimate', 5), '5 files, 1 MB');
      expect(
        estimate('silexgis_docs_estimate_none_known', 1),
        '1 file, size known only once it arrives',
      );
      await LocServ.inst.setLocale('ro');
      expect(estimate('silexgis_docs_estimate', 1), '1 fișier, 1 MB');
      expect(estimate('silexgis_docs_estimate', 20), '20 de fișiere, 1 MB');
      expect(
        estimate('silexgis_docs_estimate_some_unknown', 3),
        '3 fișiere, 1 MB plus 1 de mărime necunoscută',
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
