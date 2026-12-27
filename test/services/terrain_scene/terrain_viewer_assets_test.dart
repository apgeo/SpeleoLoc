import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/services/terrain_scene/terrain_viewer_assets.dart';

/// `node tool/terrain_viewer/build.mjs --check` says whether the bundled page
/// is what the sources build. These need no Node.
void main() {
  final bundled = [
    for (final entry in Directory(
      TerrainViewerAssets.dir,
    ).listSync(recursive: true))
      if (entry is File) p.posix.joinAll(p.split(entry.path)),
  ];

  test('every file is in a folder the app bundles', () {
    final listed = {
      for (final m in RegExp(
        r'^    - (assets/terrain_viewer/\S+/)$',
        multiLine: true,
      ).allMatches(File('pubspec.yaml').readAsStringSync()))
        m.group(1)!,
    };
    expect({for (final path in bundled) '${p.posix.dirname(path)}/'}, listed);
  });

  test('the licences are shipped with it', () {
    String text(String name) =>
        File('${TerrainViewerAssets.dir}/licenses/$name').readAsStringSync();
    expect(text('ENGINE_LICENSE.txt'), contains('AFFERO GENERAL PUBLIC'));
    expect(text('ENGINE_NOTICE.txt'), contains('AGPL-3.0-or-later'));
    expect(text('CESIUM_LICENSE.md'), contains('Apache License'));
    expect(text('OTHER_LICENSES.txt'), contains('quickselect'));
    expect(
      text('VERSIONS.txt'),
      contains('SilexGIS 3D engine ${TerrainViewerAssets.engineVersion}\n'),
    );
  });

  test('the vendored engine is the release, unchanged', () {
    const engine = 'tool/terrain_viewer/engine';
    final sums = File('$engine/SHA256SUMS').readAsLinesSync();
    expect(sums, isNotEmpty);
    final named = <String>{};
    for (final line in sums) {
      final [sum, name] = line.split(RegExp(r'\s+\*?'));
      final data = File('$engine/$name').readAsBytesSync();
      expect('${sha256.convert(data)}', sum, reason: name);
      named.add('$engine/$name');
    }
    final present = Directory('$engine/src')
        .listSync(recursive: true)
        .whereType<File>()
        .map((file) => file.path)
        .toSet();
    expect(
      present,
      named.where((path) => path.startsWith('$engine/src/')).toSet(),
    );
  });
}
