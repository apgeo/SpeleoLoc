import 'dart:convert';

import 'package:logging/logging.dart';

/// What the terrain page reports to the app
/// (`tool/terrain_viewer/src/protocol.ts`).
sealed class TerrainSceneEvent {
  const TerrainSceneEvent();

  static const protocol = 1;

  // Not through AppLogger, which needs Flutter: the page check serves the page
  // from plain Dart.
  static final _log = Logger('TerrainSceneEvent');

  /// The event in [text], or null when it is not a message of this protocol.
  ///
  /// This runs inside the WebView's message callback, where a throw would
  /// lose the message unseen, so anything malformed is dropped.
  static TerrainSceneEvent? decode(String text) {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      _log.fine('a terrain message that is not JSON was dropped');
      return null;
    }
    if (json is! Map<String, dynamic> || json['v'] != protocol) {
      _log.fine('a terrain message of another protocol was dropped');
      return null;
    }
    final event = _event(json);
    if (event == null) _log.fine('a terrain message was dropped');
    return event;
  }

  static TerrainSceneEvent? _event(Map<String, dynamic> json) => switch (json) {
    {'type': 'ready'} => const TerrainSceneReady(),
    {'type': 'groundDrawn'} => TerrainGroundDrawn(
      webglVersion: switch (json['webglVersion']) {
        final int version => version,
        _ => null,
      },
      renderer: _string(json['renderer']),
    ),
    {'type': 'caveDrawn', 'cave': final String cave} => TerrainCaveDrawn(
      cave: cave,
      walls: _named(
        TerrainWallsState.values,
        json['walls'],
        TerrainWallsState.none,
      ),
      groundHeightM: switch (json['groundHeightM']) {
        final num height when height.isFinite => height.toDouble(),
        _ => null,
      },
    ),
    {'type': 'caveWaits', 'cave': final String cave} => TerrainCaveWaits(cave),
    {'type': 'entranceTapped', 'id': final String id} => TerrainEntranceTapped(
      id,
    ),
    {'type': 'surfaceState'} => TerrainSurfaceChanged(
      cutawayAvailable: json['cutawayAvailable'] == true,
      isCutAway: json['effective'] == 'cutaway',
      pausedBy: switch (json['pausedBy']) {
        'angle' => CutawayPause.angle,
        'belowSurface' => CutawayPause.belowSurface,
        _ => null,
      },
    ),
    {'type': 'graphicsLost'} => const TerrainGraphicsLost(),
    {'type': 'graphicsRecovered'} => const TerrainGraphicsRecovered(),
    {'type': 'failed'} => TerrainSceneFailed(
      _named(
        TerrainSceneFailure.values,
        json['code'],
        TerrainSceneFailure.page,
      ),
      message: _string(json['message']),
      cave: switch (json['cave']) {
        final String cave => cave,
        _ => null,
      },
    ),
    _ => null,
  };

  static String _string(Object? value) => value is String ? value : '';

  static T _named<T extends Enum>(List<T> values, Object? name, T otherwise) =>
      values.where((v) => v.name == name).firstOrNull ?? otherwise;
}

/// The page is up and waits for the scene, the whole of it. Said again each
/// time the page was opened anew.
final class TerrainSceneReady extends TerrainSceneEvent {
  const TerrainSceneReady();
}

/// The page is being opened anew, because the system closed the server while
/// the app was away. Said by the app's side of the view, as the page cannot
/// say it itself; [TerrainSceneReady] follows, or a failure.
final class TerrainPageReopened extends TerrainSceneEvent {
  const TerrainPageReopened();
}

/// The ground in view is there, after opening or a change of areas.
final class TerrainGroundDrawn extends TerrainSceneEvent {
  const TerrainGroundDrawn({this.webglVersion, this.renderer = ''});

  /// What the phone draws with, for a problem report.
  final int? webglVersion;
  final String renderer;
}

enum TerrainWallsState {
  drawn,

  /// The survey file has none, or too many.
  none,

  /// They are there but could not be loaded; the line is drawn.
  failed,
}

/// The cave is drawn. Said again when finer ground has moved it.
final class TerrainCaveDrawn extends TerrainSceneEvent {
  const TerrainCaveDrawn({
    required this.cave,
    required this.walls,
    this.groundHeightM,
  });

  /// The name the cave is served under.
  final String cave;
  final TerrainWallsState walls;

  /// The height of the drawn ground the cave stands on, in metres above sea
  /// level; null when its own altitudes place it.
  final double? groundHeightM;
}

/// The cave is not drawn: it stands on the ground, and no height of the ground
/// has arrived there. [TerrainCaveDrawn] follows when one does.
final class TerrainCaveWaits extends TerrainSceneEvent {
  const TerrainCaveWaits(this.cave);

  /// The name the cave is served under.
  final String cave;
}

final class TerrainEntranceTapped extends TerrainSceneEvent {
  const TerrainEntranceTapped(this.id);

  final String id;
}

/// Why the ground is whole although it was asked to be cut away.
enum CutawayPause {
  /// The camera looks too flat to see into the opening.
  angle,

  /// The camera is under the ground.
  belowSurface,
}

final class TerrainSurfaceChanged extends TerrainSceneEvent {
  const TerrainSurfaceChanged({
    required this.cutawayAvailable,
    required this.isCutAway,
    this.pausedBy,
  });

  /// False on a phone whose graphics cannot cut the ground.
  final bool cutawayAvailable;
  final bool isCutAway;
  final CutawayPause? pausedBy;
}

/// The system took the graphics away. The page is building the scene again,
/// and either [TerrainGraphicsRecovered] or a failure follows.
final class TerrainGraphicsLost extends TerrainSceneEvent {
  const TerrainGraphicsLost();
}

final class TerrainGraphicsRecovered extends TerrainSceneEvent {
  const TerrainGraphicsRecovered();
}

enum TerrainSceneFailure {
  /// The page did not open, or its script failed.
  page,

  /// The WebView is older than the page can run in.
  tooOld,

  /// The phone gives the page no graphics to draw with.
  graphicsUnsupported,

  /// The graphics were taken away again right after the scene was rebuilt.
  graphicsLost,

  /// Drawing stopped with an error.
  drawing,

  /// The downloaded ground could not be read.
  ground,

  /// The cave's survey line could not be read. The ground stays drawn.
  cave,

  /// The process that drew the page died. Said by the app, not by the page.
  renderer,
}

/// Except for [TerrainSceneFailure.cave], nothing is drawn after this, and
/// only a new view can try again.
final class TerrainSceneFailed extends TerrainSceneEvent {
  const TerrainSceneFailed(this.failure, {this.message = '', this.cave});

  final TerrainSceneFailure failure;

  /// The name the cave is served under that [TerrainSceneFailure.cave] is
  /// about.
  final String? cave;

  /// For the log, never for the caver.
  final String message;
}
