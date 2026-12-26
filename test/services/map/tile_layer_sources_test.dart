import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/map/tile_layer_sources.dart';
import 'package:speleoloc/utils/build_config.dart';

void main() {
  group('builtInTileSources', () {
    test('ids are unique', () {
      final ids = builtInTileSources.map((s) => s.id).toSet();
      expect(ids.length, builtInTileSources.length);
    });

    test('every template contains x/y/z placeholders', () {
      for (final source in builtInTileSources) {
        expect(source.urlTemplate, contains('{x}'), reason: source.id);
        expect(source.urlTemplate, contains('{y}'), reason: source.id);
        expect(source.urlTemplate, contains('{z}'), reason: source.id);
      }
    });

    test('templates using {s} declare subdomains and vice versa', () {
      for (final source in builtInTileSources) {
        expect(
          source.urlTemplate.contains('{s}'),
          source.subdomains.isNotEmpty,
          reason: source.id,
        );
      }
    });

    test('the default source exists and lookup falls back to null', () {
      expect(findTileSourceById(builtInTileSourcesDefaultId), isNotNull);
      expect(findTileSourceById('no_such_source'), isNull);
    });

    // Run also with --dart-define=FEATURE_GOOGLE_LAYERS=false.
    test('Google layers are there only when the build has them', () {
      final google = builtInTileSources.where(
        (s) => s.urlTemplate.contains('google'),
      );
      expect(google, hasLength(BuildConfig.googleLayersEnabled ? 3 : 0));
    });

    test('store builds leave the Google layers out', () {
      for (final name in ['store', 'store.production']) {
        final defines =
            jsonDecode(File('build_settings.$name.json').readAsStringSync())
                as Map<String, dynamic>;
        expect(defines['FEATURE_GOOGLE_LAYERS'], 'false', reason: name);
      }
    });
  });
}
