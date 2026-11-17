import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/build_config.dart';

/// LocalizationService
///
/// Loads localization strings from JSON files in assets/i18n/.
/// Supports parameter substitution via `t('key', {'param': 'value'})`.
///
/// Listeners are told when the active language changes, so the app root can
/// hand the new locale to the framework widgets.
class LocServ extends ChangeNotifier {
  LocServ._private();
  static final LocServ inst = LocServ._private(); // instance

  String _locale = BuildConfig.defaultLocale;
  final String _defaultLocale = BuildConfig.defaultLocale;

  final Map<String, Map<String, String>> _strings = {};

  /// Whether strings have been loaded from JSON assets.
  bool _loaded = false;
  bool get isLoaded => _loaded;

  /// Load strings for a given locale from assets/i18n/<locale>.json.
  /// Only loads if not already cached.
  Future<void> _loadLocale(String locale) async {
    if (_strings.containsKey(locale)) return;
    try {
      final jsonStr = await rootBundle.loadString('assets/i18n/$locale.json');
      final Map<String, dynamic> map =
          jsonDecode(jsonStr) as Map<String, dynamic>;
      _strings[locale] = map.map((k, v) => MapEntry(k, v.toString()));
      // Month and weekday names for the language; intl ships them but loads
      // none until asked.
      await initializeDateFormatting(locale);
    } catch (e, st) {
      // locale file not found or parse error – leave empty
      AppLogger.of('LocServ').warning(
        'Failed to load locale "$locale"; falling back to defaults',
        e,
        st,
      );
    }
  }

  /// Codes of every bundle under assets/i18n/, or empty when the asset
  /// manifest cannot be read.
  Future<List<String>> _shippedLocales() async {
    try {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      const prefix = 'assets/i18n/';
      const suffix = '.json';
      return [
        for (final asset in manifest.listAssets())
          if (asset.startsWith(prefix) && asset.endsWith(suffix))
            asset.substring(prefix.length, asset.length - suffix.length),
      ];
    } catch (e, st) {
      AppLogger.of(
        'LocServ',
      ).warning('Asset manifest unreadable; loading known locales only', e, st);
      return const [];
    }
  }

  /// Load default and fallback locales plus every other shipped bundle, so
  /// the language picker and the framework widgets offer all of them. Call
  /// once at app startup (e.g. in main).
  Future<void> load() async {
    await _loadLocale('en');
    await _loadLocale(_defaultLocale);
    if (_locale != _defaultLocale && _locale != 'en') {
      await _loadLocale(_locale);
    }
    for (final code in await _shippedLocales()) {
      await _loadLocale(code);
    }
    _loaded = true;
  }

  /// The currently active locale code.
  String get locale => _locale;

  Future<void> setLocale(String locale) async {
    _locale = locale;
    await _loadLocale(locale);
    notifyListeners();
  }

  /// The active language as a locale intl has date symbols for, so a
  /// `DateFormat` built with it never throws for a language intl lacks.
  String get dateLocale =>
      DateFormat.localeExists(_locale) ? _locale : _defaultLocale;

  /// Return list of supported locale codes.
  List<String> supportedLocales() => _strings.keys.toList();

  /// The name a language calls itself (each bundle's `language_name`), for the
  /// language picker; the bare [code] when that bundle has none.
  String languageName(String code) => _strings[code]?['language_name'] ?? code;

  /// Makes [strings] available as [locale] without an asset behind it.
  ///
  /// For the UI tests' pseudo-locale: every English string lengthened and
  /// accented, so a layout that only fits today's translations shows up
  /// before a longer language arrives. Nothing in the app calls this.
  @visibleForTesting
  void installStrings(String locale, Map<String, String> strings) {
    _strings[locale] = Map.of(strings);
  }

  /// Translate [key] using the current locale.
  ///
  /// Supports parameter substitution: placeholders written as `{paramName}`
  /// in the JSON value are replaced with matching entries from [params].
  ///
  /// Example:
  ///   JSON: `"greeting": "Hello, {name}!"`
  ///   Dart: `LocServ.inst.t('greeting', {'name': 'World'})` → `"Hello, World!"`
  String t(String key, [Map<String, String>? params]) {
    String result = _strings[_locale]?[key] ?? _strings['en']?[key] ?? key;
    if (params != null && params.isNotEmpty) {
      params.forEach((k, v) {
        result = result.replaceAll('{$k}', v);
      });
    }
    return result;
  }

  /// Translate [key] for [count] of something, in the grammatical number
  /// the active language uses for it.
  ///
  /// The bundle holds one entry per plural category of the language, as
  /// `<key>_one`, `<key>_few`, `<key>_other` and so on: English needs `one`
  /// and `other`, Romanian also `few` (which is how "20 de hărți" differs
  /// from "19 hărți"). A category the bundle has no entry for falls back to
  /// `<key>_other`. [params] are filled in as by [t]; the number itself is
  /// not added, so a caller passes it under the name its string uses.
  String plural(String key, num count, [Map<String, String>? params]) {
    // The language's own rule only: an exact "zero" or "one" shortcut would
    // pick English forms for Romanian's 0, which takes `few`.
    final category = Intl.pluralLogic(
      count,
      locale: _locale,
      zero: 'zero',
      one: 'one',
      two: 'two',
      few: 'few',
      many: 'many',
      other: 'other',
      useExplicitNumberCases: false,
    );
    final exact = '${key}_$category';
    final strings = _strings[_locale] ?? _strings['en'];
    final chosen = strings?.containsKey(exact) ?? false
        ? exact
        : '${key}_other';
    return t(chosen, params);
  }
}
