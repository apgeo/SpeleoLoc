import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Keys that appear in a `.t('…')`-shaped string but are not real lookups
/// (documentation examples and the like).
const _allowlist = {'greeting'};

/// Key families composed at run time (`t('ftp_phase_${phase.name}')`), so no
/// literal for them exists in lib/. Each prefix must still be composed
/// somewhere, which the dead-key test checks, so the list cannot go stale.
const _dynamicPrefixes = {
  'coordinate_format_',
  'ftp_phase_',
  'ftp_protocol_',
  'place_code_strategy_',
  'silexgis_docs_kind_',
  'sort_cave_place_field_',
  'sort_field_',
};

/// Keys that still count inside a single string and so read wrongly for some
/// numbers. The list may only shrink: converting a key means removing it here.
const _countedWithoutPlural = {
  'trip_status_points',
  'trip_points_short',
  'trip_media_result_duplicates',
  'next_undefined_place_count',
  'beacon_lab_log_exported',
  'ruuvi_history_range_empty',
  'ruuvi_download_downloading',
  'ruuvi_download_done',
  'ruuvi_history_exported',
  'silexgis_set_roots',
  'silexgis_unresolved',
  'silexgis_review_waiting',
  'silexgis_decisions_to_make',
  'silexgis_kept_after_removal',
  'silexgis_delete_travels_some',
  'silexgis_docs_downloaded',
  'silexgis_docs_already_held',
  'silexgis_docs_unavailable',
  'silexgis_docs_withheld',
  'silexgis_docs_failed',
  'silexgis_files_waiting',
  'silexgis_files_wifi',
  'silexgis_files_quota',
  'silexgis_files_too_large',
  'silexgis_files_type',
  'silexgis_files_missing',
  'silexgis_files_not_matching',
  'silexgis_files_failed',
  'silexgis_trip_collisions',
  'silexgis_raster_collisions',
  'silexgis_raster_pictures_missing',
  'silexgis_model_mappings_dropped',
  'silexgis_mobile_data_body',
  'model_search_station_hint',
};

/// Guards `assets/i18n/*.json` against code referencing keys that no locale
/// defines — `LocServ.t` falls back to the raw key string, so a missing key
/// leaks identifiers like `select_all` straight into the UI (this happened;
/// see review 2026-07-17 batch 6).
///
/// Only literal `.t('key')` / `.t('key', {...})` call sites are checkable for
/// the missing-key direction; keys passed indirectly (e.g. product-tour
/// `titleLocKey` fields) are covered by the dead-key test below, which counts
/// any quoted occurrence of a key in lib/.
void main() {
  test('every literal t(<key>) exists in every locale file', () {
    final keyPattern = RegExp(r"\.t\(\s*'([a-z0-9_]+)'");
    // A plural lookup needs at least its fallback form in every language.
    final pluralPattern = RegExp(r"\.plural\(\s*'([a-z0-9_]+)'");
    final usedKeys = <String, String>{}; // key → first file using it

    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final source = entity.readAsStringSync();
      for (final match in keyPattern.allMatches(source)) {
        usedKeys.putIfAbsent(match.group(1)!, () => entity.path);
      }
      for (final match in pluralPattern.allMatches(source)) {
        usedKeys.putIfAbsent('${match.group(1)!}_other', () => entity.path);
      }
    }
    usedKeys.removeWhere((k, _) => _allowlist.contains(k));
    expect(
      usedKeys,
      isNotEmpty,
      reason:
          'key extraction found nothing — '
          'the regex or the working directory is broken',
    );

    final localeFiles = Directory('assets/i18n')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))
        .toList();
    expect(localeFiles, isNotEmpty);

    final failures = <String>[];
    for (final locale in localeFiles) {
      final defined =
          (jsonDecode(locale.readAsStringSync()) as Map<String, dynamic>).keys
              .toSet();
      for (final entry in usedKeys.entries) {
        if (!defined.contains(entry.key)) {
          failures.add(
            '${locale.path}: missing "${entry.key}" (used in ${entry.value})',
          );
        }
      }
    }

    expect(
      failures,
      isEmpty,
      reason:
          'Missing i18n keys — add them to the locale file(s):\n'
          '${failures.join('\n')}',
    );
  });

  test('every locale defines the same keys, with the same placeholders', () {
    Map<String, dynamic> load(String name) =>
        jsonDecode(File('assets/i18n/$name.json').readAsStringSync())
            as Map<String, dynamic>;
    final en = load('en');
    final ro = load('ro');
    final placeholder = RegExp(r'\{\w+\}');
    List<String> placeholders(Object? text) =>
        (placeholder.allMatches('$text').map((m) => m[0]!).toList()..sort());

    // Languages differ in which plural forms they have: Romanian has a
    // `few` that English lacks. A form like that may be in one bundle only,
    // as long as both have the `other` it falls back to.
    final pluralForm = RegExp(r'^(.+)_(zero|two|few|many)$');
    bool isOwnPluralForm(String key) {
      final base = pluralForm.firstMatch(key)?.group(1);
      return base != null &&
          en.containsKey('${base}_other') &&
          ro.containsKey('${base}_other');
    }

    expect(
      en.keys
          .toSet()
          .difference(ro.keys.toSet())
          .where((k) => !isOwnPluralForm(k)),
      isEmpty,
      reason: 'defined in en.json only',
    );
    expect(
      ro.keys
          .toSet()
          .difference(en.keys.toSet())
          .where((k) => !isOwnPluralForm(k)),
      isEmpty,
      reason: 'defined in ro.json only',
    );
    // A language's own plural form has to fill in what the shared `other`
    // form does.
    String otherForm(String key) =>
        '${pluralForm.firstMatch(key)!.group(1)}_other';
    final mismatched = [
      for (final key in en.keys)
        if (ro.containsKey(key) &&
            placeholders(en[key]).join() != placeholders(ro[key]).join())
          key,
      for (final key in ro.keys)
        if (!en.containsKey(key) &&
            isOwnPluralForm(key) &&
            placeholders(ro[key]).join() !=
                placeholders(en[otherForm(key)]).join())
          key,
    ];
    expect(mismatched, isEmpty, reason: 'placeholders differ between locales');
  });

  test('Romanian uses comma-below diacritics, never the cedilla forms', () {
    final ro =
        jsonDecode(File('assets/i18n/ro.json').readAsStringSync())
            as Map<String, dynamic>;
    // U+015E/U+015F/U+0162/U+0163 render as a different glyph from the
    // comma-below letters and break searching and sorting.
    final cedilla = RegExp('[\u015E\u015F\u0162\u0163]');
    final offenders = [
      for (final entry in ro.entries)
        if (cedilla.hasMatch('${entry.value}')) entry.key,
    ];
    expect(offenders, isEmpty, reason: 'cedilla letters in ro.json');
  });

  test('no key in en.json is unused in lib/', () {
    final source = StringBuffer();
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is File && entity.path.endsWith('.dart')) {
        source.writeln(entity.readAsStringSync());
      }
    }
    final text = source.toString();
    final literals = RegExp(
      r'''['"]([a-z0-9_]+)['"]''',
    ).allMatches(text).map((m) => m.group(1)!).toSet();
    final composed = RegExp(
      r'''['"]([a-z0-9_]+_)\$''',
    ).allMatches(text).map((m) => m.group(1)!).toSet();
    expect(
      _dynamicPrefixes.difference(composed),
      isEmpty,
      reason: 'allow-listed prefixes no code composes any more',
    );

    final plural = RegExp(r'^(.+)_(zero|one|two|few|many|other)$');
    // A dialog's title and body are looked up as '<base>_title' / '<base>_body'.
    final titleBody = RegExp(r'^(.+)_(title|body)$');
    bool used(String key) {
      if (literals.contains(key)) return true;
      if (_dynamicPrefixes.any(key.startsWith)) return true;
      final pluralBase = plural.firstMatch(key)?.group(1);
      if (pluralBase != null && literals.contains(pluralBase)) return true;
      final titleBase = titleBody.firstMatch(key)?.group(1);
      return titleBase != null && literals.contains(titleBase);
    }

    final en =
        jsonDecode(File('assets/i18n/en.json').readAsStringSync())
            as Map<String, dynamic>;
    final dead = [
      for (final key in en.keys)
        if (!used(key)) key,
    ];
    expect(
      dead,
      isEmpty,
      reason:
          'Keys no code in lib/ refers to; remove them from every locale '
          'file, or allow-list the prefix if they are composed at run time',
    );
  });

  test('no translation hedges a plural with "(s)" or a slash', () {
    // Plural wording belongs in `<key>_one` / `<key>_other` (and `_few`), which
    // LocServ.plural picks by count.
    final hedge = RegExp(
      r'[a-zăâîșț]\((s|e|i|uri|ri|le|ele)\)|peșteră/peșteri',
    );
    final offenders = <String>[];
    for (final locale in ['en', 'ro']) {
      final bundle =
          jsonDecode(File('assets/i18n/$locale.json').readAsStringSync())
              as Map<String, dynamic>;
      for (final entry in bundle.entries) {
        if (hedge.hasMatch('${entry.value}')) {
          offenders.add('$locale: ${entry.key}');
        }
      }
    }
    expect(offenders, isEmpty);
  });

  test('a count placeholder before a word sits in a plural key', () {
    // "1 points" and Romanian's "20 puncte" (instead of "20 de puncte") come
    // from a count inside a single string. A count that is followed by a word
    // takes its number from `<key>_one` / `<key>_few` / `<key>_other`; unit
    // abbreviations such as "{n} min" take no plural.
    final en =
        jsonDecode(File('assets/i18n/en.json').readAsStringSync())
            as Map<String, dynamic>;
    final plural = RegExp(r'_(zero|one|two|few|many|other)$');
    final counted = RegExp(r'\{(count|n)\}\s+(?!(min|h)\b)\w');
    final offenders = {
      for (final entry in en.entries)
        if (!plural.hasMatch(entry.key) && counted.hasMatch('${entry.value}'))
          entry.key,
    };
    expect(
      offenders.difference(_countedWithoutPlural),
      isEmpty,
      reason: 'make these plural keys and read them with LocServ.plural',
    );
    expect(
      _countedWithoutPlural.difference(offenders),
      isEmpty,
      reason: 'converted already; remove them from the allow-list',
    );
  });
}
