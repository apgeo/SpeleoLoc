import 'package:speleoloc/services/cave_model/model_viewer_engine.dart';
import 'package:speleoloc/utils/localization.dart';

/// What the screens call each viewer.
extension ModelViewerEngineText on ModelViewerEngine {
  String get title => LocServ.inst.t(switch (this) {
    ModelViewerEngine.caveview => 'model_viewer_caveview',
    ModelViewerEngine.lochviewer => 'model_viewer_lochviewer',
  });

  String get description => LocServ.inst.t(switch (this) {
    ModelViewerEngine.caveview => 'model_viewer_caveview_desc',
    ModelViewerEngine.lochviewer => 'model_viewer_lochviewer_desc',
  });

  /// The action that opens the model in this viewer.
  String get openIn => LocServ.inst.t(switch (this) {
    ModelViewerEngine.caveview => 'model_open_in_caveview',
    ModelViewerEngine.lochviewer => 'model_open_in_lochviewer',
  });

  /// The viewer one press on the model's screen goes to from this one.
  ModelViewerEngine get other => switch (this) {
    ModelViewerEngine.caveview => ModelViewerEngine.lochviewer,
    ModelViewerEngine.lochviewer => ModelViewerEngine.caveview,
  };
}
