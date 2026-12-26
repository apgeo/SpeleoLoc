import 'dart:convert';

import 'package:speleoloc/services/cave_model/model_splay_offset.dart';
import 'package:speleoloc/utils/app_logger.dart';

/// What the 3D viewer's page reports to the app (protocol 1, see
/// `assets/caveview/host/bridge.js`).
sealed class ModelViewerEvent {
  const ModelViewerEvent();

  static const protocol = 1;

  static final _log = AppLogger.of('ModelViewerEvent');

  /// The event in [text], or null when it is not a message of this protocol.
  ///
  /// The page is the app's own, but what it relays comes from a survey file
  /// and from CaveView, so anything malformed is dropped rather than thrown:
  /// this runs inside the WebView's message callback, where a throw would
  /// lose the message unseen. A field of the wrong type reads as one left
  /// out, so a drawn survey still reports itself drawn.
  static ModelViewerEvent? decode(String text) {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      _log.fine('a viewer message that is not JSON was dropped');
      return null;
    }
    if (json is! Map<String, dynamic> || json['v'] != protocol) {
      _log.fine('a viewer message of another protocol was dropped');
      return null;
    }
    final event = _event(json);
    if (event == null) {
      _log.fine('a viewer message was dropped: "${_string(json['type'])}"');
    }
    return event;
  }

  static ModelViewerEvent? _event(Map<String, dynamic> json) =>
      switch (json['type']) {
        'ready' => ModelViewerReady(
          engine: _string(json['engine']),
          engineVersion: _string(json['engineVersion']),
          capabilities: switch (json['capabilities']) {
            final List<Object?> names => names.whereType<String>().toSet(),
            _ => null,
          },
        ),
        'loaded' => ModelViewerLoaded(stations: _int(json['stations']) ?? 0),
        'error' => ModelViewerFailed(
          code: _string(json['code']),
          message: _string(json['message']),
        ),
        'stationTapped' => switch (json['station']) {
          final String station => ModelViewerStationTapped(
            station: station,
            x: _double(json['x']),
            y: _double(json['y']),
            z: _double(json['z']),
          ),
          _ => null,
        },
        'marksResolved' => ModelMarksResolved(
          unresolved: _strings(json['unresolved']),
        ),
        'markTapped' => ModelMarkTapped(ids: _strings(json['ids'])),
        'stationInfo' => switch (json['station']) {
          final String station => ModelStationInfo(
            station: station,
            x: _double(json['x']),
            y: _double(json['y']),
            z: _double(json['z']),
            splays: [
              for (final s in _list(json['splays']))
                ?ModelSplayOffset.fromList(s),
            ],
          ),
          _ => null,
        },
        'stations' => ModelStationList(names: _strings(json['names'])),
        'openFullViewer' => switch (json['state']) {
          final Map<String, dynamic> state => ModelViewerOpenFull(state: state),
          _ => null,
        },
        'splayPicked' => switch ((
          json['station'],
          ModelSplayOffset.fromList(json['offset']),
        )) {
          (final String station, final ModelSplayOffset offset) =>
            ModelSplayPicked(station: station, offset: offset),
          _ => null,
        },
        'splayPickerEmpty' => ModelSplayPickerEmpty(
          station: _string(json['station']),
        ),
        'trailInfo' => ModelTrailInfo(
          id: _string(json['id']),
          lengthMetres: _double(json['lengthM']) ?? 0,
          gaps: _int(json['gaps']) ?? 0,
          atLength: [for (final v in _list(json['atLength'])) _double(v)],
        ),
        _ => null,
      };

  static String _string(Object? value) => value is String ? value : '';

  static List<String> _strings(Object? value) =>
      value is List ? value.whereType<String>().toList() : const [];

  static double? _double(Object? value) =>
      value is num ? value.toDouble() : null;

  /// Null for anything but a finite number: `toInt` throws on infinity and
  /// NaN.
  static int? _int(Object? value) =>
      value is num && value.isFinite ? value.toInt() : null;

  static List<Object?> _list(Object? value) =>
      value is List ? value : const <Object?>[];
}

/// The page is up and the viewer exists; the survey may still be loading.
final class ModelViewerReady extends ModelViewerEvent {
  const ModelViewerReady({
    required this.engine,
    required this.engineVersion,
    this.capabilities,
  });

  final String engine;
  final String engineVersion;

  /// The commands the page carries out, by their `type`; any other is
  /// answered with an `unsupported` error. Null from a page that does not
  /// say, which carries out every command.
  final Set<String>? capabilities;
}

/// The survey is drawn.
final class ModelViewerLoaded extends ModelViewerEvent {
  const ModelViewerLoaded({required this.stations});

  final int stations;
}

/// Something failed: `load` (the file could not be read), `notFound` (a
/// command named a station the model does not have), `unsupported` (the
/// page's viewer has no counterpart for the command named in [message]),
/// `script`, `page` (the WebView could not open the page) or `renderer` (the
/// process drawing the page died, and the page with it). The last two come
/// from the app's side; a page cannot report them.
final class ModelViewerFailed extends ModelViewerEvent {
  const ModelViewerFailed({required this.code, required this.message});

  final String code;
  final String message;
}

/// A station was tapped. [station] is CaveView's dotted path for it, the
/// spelling SilexGIS also stores; the coordinates are the model's own, in
/// metres east, north and up.
final class ModelViewerStationTapped extends ModelViewerEvent {
  const ModelViewerStationTapped({
    required this.station,
    this.x,
    this.y,
    this.z,
  });

  final String station;
  final double? x;
  final double? y;
  final double? z;
}

/// The marks [SetModelMarks] could not place: their station is not in the
/// loaded model.
final class ModelMarksResolved extends ModelViewerEvent {
  const ModelMarksResolved({required this.unresolved});

  final List<String> unresolved;
}

/// A mark was tapped; several when they share a station.
final class ModelMarkTapped extends ModelViewerEvent {
  const ModelMarkTapped({required this.ids});

  final List<String> ids;
}

final class ModelStationInfo extends ModelViewerEvent {
  const ModelStationInfo({
    required this.station,
    required this.splays,
    this.x,
    this.y,
    this.z,
  });

  final String station;
  final double? x;
  final double? y;
  final double? z;
  final List<ModelSplayOffset> splays;
}

final class ModelStationList extends ModelViewerEvent {
  const ModelStationList({required this.names});

  final List<String> names;
}

final class ModelSplayPicked extends ModelViewerEvent {
  const ModelSplayPicked({required this.station, required this.offset});

  final String station;
  final ModelSplayOffset offset;
}

/// The station has no splays to pick from.
final class ModelSplayPickerEmpty extends ModelViewerEvent {
  const ModelSplayPickerEmpty({required this.station});

  final String station;
}

/// A route drawn by [SetModelTrail]: its length along the survey, how many
/// pairs of stations the survey could not join, and how far along it each
/// given station lies — null for a station the survey does not have, so that
/// an index here is the index of the station given.
final class ModelTrailInfo extends ModelViewerEvent {
  const ModelTrailInfo({
    required this.id,
    required this.lengthMetres,
    required this.gaps,
    required this.atLength,
  });

  final String id;
  final double lengthMetres;
  final int gaps;
  final List<double?> atLength;
}

/// The caver asked the viewer's small strip to open its whole interface on a
/// screen of its own. [state] is where they were — camera, marked station,
/// options — as the viewer gave it; the app does not read it, only hands it
/// to the page it opens ([ResumeModelView]).
final class ModelViewerOpenFull extends ModelViewerEvent {
  const ModelViewerOpenFull({required this.state});

  final Map<String, Object?> state;
}
