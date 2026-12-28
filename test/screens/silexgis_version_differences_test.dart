import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/silexgis/silexgis_version_comparison.dart';

/// The comparison names its fields by a key built from the field, which the
/// literal-key check of the locale files cannot see.
void main() {
  test('every compared field has a label in every locale', () {
    for (final locale in <String>['en', 'ro']) {
      final strings =
          jsonDecode(File('assets/i18n/$locale.json').readAsStringSync())
              as Map<String, Object?>;
      for (final field in SilexgisComparedField.values) {
        expect(
          strings['silexgis_compare_field_${field.name}'],
          isA<String>(),
          reason: '$locale: ${field.name}',
        );
      }
    }
  });
}
