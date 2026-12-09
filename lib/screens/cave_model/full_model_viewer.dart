import 'package:speleoloc/services/cave_model/model_viewer_engine.dart';

/// The second viewer's whole interface — its panels and toolbars — on a
/// screen of its own, opened from its compact strip. It continues from
/// [state], which that strip handed over; the app passes it on unread.
class FullModelViewer {
  const FullModelViewer(this.state);

  /// Only LochViewer has a whole interface to open; CaveView's page is the
  /// one the app shows.
  static const engine = ModelViewerEngine.lochviewer;

  /// The host page that mounts it, beside the compact one.
  static const page = 'full.html';

  final Map<String, Object?> state;
}
