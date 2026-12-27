import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:speleoloc/services/loopback_site.dart';
import 'package:speleoloc/services/terrain_scene/terrain_viewer_assets.dart';
import 'package:speleoloc/utils/build_config.dart';

/// Puts the licences of what the 3D terrain view is made of on the app's
/// licence page. Flutter collects those of the Dart packages by itself, but
/// knows nothing of a page kept among the assets or of code ported into the
/// app.
///
/// Read only when the licence page is opened.
void registerTerrainLicences(
  AssetBytesLoader Function() loader, {
  bool isBuiltIn = BuildConfig.terrain3dEnabled,
}) {
  if (isBuiltIn) LicenseRegistry.addLicense(() => terrainLicences(loader()));
}

@visibleForTesting
Stream<LicenseEntry> terrainLicences(AssetBytesLoader load) async* {
  Future<String> text(String name) async {
    final data = await load('${TerrainViewerAssets.dir}/licenses/$name');
    // The rest of the licence page must not fail with it.
    if (data == null) return 'licenses/$name is missing from this build.';
    return utf8.decode(Uint8List.sublistView(data));
  }

  yield LicenseEntryWithLineBreaks(
    ['SilexGIS 3D engine'],
    '${await text('ENGINE_NOTICE.txt')}\n\n${await text('ENGINE_LICENSE.txt')}',
  );
  // Names the works of others that CesiumJS contains, with their licences.
  yield LicenseEntryWithLineBreaks([
    'CesiumJS',
  ], await text('CESIUM_LICENSE.md'));
  yield LicenseEntryWithLineBreaks([
    'CesiumJS',
  ], await text('OTHER_LICENSES.txt'));
  yield const LicenseEntryWithLineBreaks(['Martini'], martiniLicence);
}

/// Of the mesher in `terrain_mesher.dart`, whose head has the same words.
@visibleForTesting
const String martiniLicence = '''
The mesh of the 3D ground is a port of Martini, https://github.com/mapbox/martini

ISC License

Copyright (c) 2019, Mapbox

Permission to use, copy, modify, and/or distribute this software for any purpose with or without fee is hereby granted, provided that the above copyright notice and this permission notice appear in all copies.

THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
''';
