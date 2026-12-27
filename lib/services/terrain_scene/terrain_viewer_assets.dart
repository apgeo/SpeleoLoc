/// Where the terrain page, the 3D engine and CesiumJS sit among the app's
/// assets, as `tool/terrain_viewer/build.mjs` writes them.
abstract final class TerrainViewerAssets {
  /// The release of the SilexGIS 3D engine the page is built from.
  /// `build.mjs` names the directory after it; pubspec.yaml lists it.
  static const engineVersion = '1.1.1';

  static const dir = 'assets/terrain_viewer/$engineVersion';
}
