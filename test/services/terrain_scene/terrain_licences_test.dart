import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/services/terrain_scene/terrain_licences.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/about_app_dialog.dart';

Future<ByteData?> _fromDisk(String key) =>
    SynchronousFuture(File(key).readAsBytesSync().buffer.asByteData());

String _textOf(LicenseEntry entry) =>
    entry.paragraphs.map((paragraph) => paragraph.text).join('\n');

/// Whatever the line breaks and comment marks between the words.
String _words(String text) =>
    text.replaceAll('//', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(LicenseRegistry.reset);

  test('everything the view brings has its licence', () async {
    final entries = await terrainLicences(_fromDisk).toList();
    String of(String name) => entries
        .where((entry) => entry.packages.contains(name))
        .map(_textOf)
        .join('\n');

    expect(
      of('SilexGIS 3D engine'),
      allOf(
        contains('AGPL-3.0-or-later'),
        contains('https://github.com/apgeo/silexgis'),
        contains('GNU AFFERO GENERAL PUBLIC LICENSE'),
      ),
    );
    expect(
      of('CesiumJS'),
      allOf(
        contains('CesiumJS Contributors'),
        contains('Apache License'),
        contains('Third-Party Code'),
        contains('meshoptimizer'),
        // In the page, but not in the list of CesiumJS itself.
        contains('quickselect'),
        contains('@spz-loader/core'),
      ),
    );
    expect(of('Martini'), contains('Copyright (c) 2019, Mapbox'));
  });

  test('the words on the mesher are those in its source', () {
    final source = _words(
      File(
        'lib/services/terrain/convert/terrain_mesher.dart',
      ).readAsStringSync(),
    );
    final licence = _words(martiniLicence);
    expect(source, contains(licence.substring(licence.indexOf('ISC'))));
  });

  test('a build without the view does not list them', () async {
    LicenseRegistry.reset();
    registerTerrainLicences(() => _fromDisk, isBuiltIn: false);
    expect(await LicenseRegistry.licenses.toList(), isEmpty);
    registerTerrainLicences(() => _fromDisk, isBuiltIn: true);
    expect(await LicenseRegistry.licenses.toList(), hasLength(4));
  });

  testWidgets('they can be read from the about dialog', (tester) async {
    await tester.runAsync(() async {
      await LocServ.inst.setLocale('en');
      await LocServ.inst.load();
    });
    LicenseRegistry.reset();
    registerTerrainLicences(() => _fromDisk, isBuiltIn: true);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showAboutAppDialog(context),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(LocServ.inst.t('about_licences')));
    await tester.pumpAndSettle();
    for (final name in ['SilexGIS 3D engine', 'CesiumJS', 'Martini']) {
      expect(find.text(name), findsOneWidget);
    }
    await tester.tap(find.text('Martini'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2019, Mapbox'), findsOneWidget);
  });
}
