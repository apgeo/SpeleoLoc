import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/cave_model/lochviewer_assets.dart';

/// The vendored LochViewer release is the component desk's folder byte for
/// byte: a checkout that rewrote line endings, or a hand edit, would ship a
/// library the release was never tested as.
void main() {
  final dir = Directory(LochViewerAssets.libraryDir);
  final sums = File('${LochViewerAssets.libraryDir}.SHA256SUMS');

  Map<String, String> listed() => {
    for (final line in sums.readAsLinesSync().where((l) => l.trim().isNotEmpty))
      line.substring(66).replaceFirst(RegExp(r'^\./'), ''): line.substring(
        0,
        64,
      ),
  };

  test('every file matches the release\'s checksum list', () {
    final expected = listed();
    expect(expected, isNotEmpty);
    final changed = [
      for (final MapEntry(key: path, value: sum) in expected.entries)
        if (!File('${dir.path}/$path').existsSync() ||
            sha256
                    .convert(File('${dir.path}/$path').readAsBytesSync())
                    .toString() !=
                sum)
          path,
    ];
    expect(changed, isEmpty, reason: 'changed or missing');
  });

  test('holds nothing the release does not list', () {
    final expected = listed().keys.toSet();
    final present = {
      for (final f in dir.listSync(recursive: true).whereType<File>())
        f.path.substring(dir.path.length + 1),
    };
    expect(present.difference(expected), isEmpty);
  });

  test('is the only release vendored', () {
    final releases = Directory('assets/lochviewer')
        .listSync()
        .whereType<Directory>()
        .map((d) => d.uri.pathSegments.where((s) => s.isNotEmpty).last)
        .where((name) => name.startsWith('v'));
    expect(releases, [LochViewerAssets.version]);
  });
}
