import 'package:speleoloc/services/cave_model/caveview_assets.dart';
import 'package:speleoloc/services/cave_model/lochviewer_assets.dart';

/// The viewers a survey model can be drawn with. Each is a host page of its
/// own that answers the same messages, served beside the library it loads:
/// the page reaches the library at `../<libraryArea>/`.
enum ModelViewerEngine {
  caveview(
    hostDir: CaveViewAssets.hostDir,
    libraryArea: 'caveview',
    libraryDir: CaveViewAssets.buildDir,
  ),

  /// dankez's LochViewer, as the SilexGIS fork builds it for hosts.
  lochviewer(
    hostDir: LochViewerAssets.hostDir,
    libraryArea: 'lochviewer',
    libraryDir: LochViewerAssets.libraryDir,
  );

  const ModelViewerEngine({
    required this.hostDir,
    required this.libraryArea,
    required this.libraryDir,
  });

  final String hostDir;
  final String libraryArea;
  final String libraryDir;

  static ModelViewerEngine? byName(Object? name) {
    for (final engine in values) {
      if (engine.name == name) return engine;
    }
    return null;
  }
}
