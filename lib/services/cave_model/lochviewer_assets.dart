/// Where the second 3D viewer's host page and the vendored LochViewer
/// library sit among the app's assets.
abstract final class LochViewerAssets {
  /// The release folder's name on the component desk.
  /// `tool/refresh_lochviewer.sh` writes each release to a directory of its
  /// own; pubspec.yaml lists the same directory.
  static const version = 'v2.5.15-slx.4-preview.1';

  static const hostDir = 'assets/lochviewer/host';
  static const libraryDir = 'assets/lochviewer/$version';
}
