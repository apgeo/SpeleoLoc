import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Keys that appear in a `.t('…')`-shaped string but are not real lookups
/// (documentation examples and the like).
const _allowlist = {'greeting'};

/// Guards `assets/i18n/*.json` against code referencing keys that no locale
/// defines — `LocServ.t` falls back to the raw key string, so a missing key
/// leaks identifiers like `select_all` straight into the UI (this happened;
/// see review 2026-07-17 batch 6).
///
/// Only literal `.t('key')` / `.t('key', {...})` call sites are checkable;
/// keys passed indirectly (e.g. product-tour `titleLocKey` fields) are not
/// covered, which is also why the reverse check (orphaned keys) is not done.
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
}
