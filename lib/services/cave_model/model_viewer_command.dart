import 'dart:convert';

import 'package:speleoloc/services/cave_model/model_splay_offset.dart';
import 'package:speleoloc/services/cave_model/model_viewer_event.dart';

/// The directions the viewer can be turned to look from in one step.
enum ModelView { plan, north, east, south, west }

/// What the app asks of the 3D viewer's page (protocol 1, see
/// `assets/caveview/host/bridge.js`).
sealed class ModelViewerCommand {
  const ModelViewerCommand();

  Map<String, Object?> get _fields;

  /// The message's `type`, the name a page lists among its capabilities.
  String get type => _fields['type']! as String;

  String encode() => jsonEncode({'v': ModelViewerEvent.protocol, ..._fields});
}

final class SetModelView extends ModelViewerCommand {
  static const kind = 'setView';

  const SetModelView(this.view);

  final ModelView view;

  @override
  Map<String, Object?> get _fields => {'type': kind, 'view': view.name};
}

/// Centres the camera on [station]; [spanMetres] narrows the view to about
/// that width of survey around it.
final class FocusModelStation extends ModelViewerCommand {
  static const kind = 'focusStation';

  const FocusModelStation(this.station, {this.spanMetres});

  final String station;
  final double? spanMetres;

  @override
  Map<String, Object?> get _fields => {
    'type': kind,
    'station': station,
    if (spanMetres != null) 'span': spanMetres,
  };
}

/// One of the app's marks on the model: a mapped place, drawn larger than a
/// station and labelled. [color] is a CSS colour.
class ModelMark {
  const ModelMark({
    required this.id,
    required this.station,
    required this.label,
    required this.color,
    this.offset,
  });

  final String id;
  final String station;
  final ModelSplayOffset? offset;
  final String label;
  final String color;

  Map<String, Object?> toJson() => {
    'id': id,
    'station': station,
    if (offset != null) 'offset': offset!.toList(),
    'label': label,
    'color': color,
  };
}

/// Replaces every mark of the app's with [marks]; answered by
/// [ModelMarksResolved].
final class SetModelMarks extends ModelViewerCommand {
  static const kind = 'setMarks';

  const SetModelMarks(this.marks);

  final List<ModelMark> marks;

  @override
  Map<String, Object?> get _fields => {
    'type': kind,
    'marks': [for (final m in marks) m.toJson()],
  };
}

/// Highlights [station], or clears the highlight when null.
final class HighlightModelStation extends ModelViewerCommand {
  static const kind = 'highlight';

  const HighlightModelStation(this.station);

  final String? station;

  @override
  Map<String, Object?> get _fields => {'type': kind, 'station': station};
}

/// Asks for a station's position and splays; answered by [ModelStationInfo].
final class GetModelStation extends ModelViewerCommand {
  static const kind = 'getStation';

  const GetModelStation(this.station);

  final String station;

  @override
  Map<String, Object?> get _fields => {'type': kind, 'station': station};
}

/// Asks for every station's name; answered by [ModelStationList].
final class ListModelStations extends ModelViewerCommand {
  static const kind = 'listStations';

  const ListModelStations();

  @override
  Map<String, Object?> get _fields => {'type': kind};
}

/// Shows the far end of each splay of [station] as a tappable dot; answered
/// by [ModelSplayPicked] or [ModelSplayPickerEmpty].
final class ShowSplayPicker extends ModelViewerCommand {
  static const kind = 'showSplayPicker';

  const ShowSplayPicker(this.station);

  final String station;

  @override
  Map<String, Object?> get _fields => {'type': kind, 'station': station};
}

final class HideSplayPicker extends ModelViewerCommand {
  static const kind = 'hideSplayPicker';

  const HideSplayPicker();

  @override
  Map<String, Object?> get _fields => {'type': kind};
}

/// Places, or moves over [durationMs], a labelled marker for someone: "you
/// are here", or a caver on a replayed trip.
final class SetModelPerson extends ModelViewerCommand {
  static const kind = 'setPerson';

  const SetModelPerson({
    required this.id,
    required this.station,
    required this.label,
    required this.color,
    this.durationMs,
  });

  final String id;
  final String station;
  final String label;
  final String color;
  final int? durationMs;

  @override
  Map<String, Object?> get _fields => {
    'type': kind,
    'id': id,
    'station': station,
    'label': label,
    'color': color,
    if (durationMs != null) 'duration': durationMs,
  };
}

final class RemoveModelPerson extends ModelViewerCommand {
  static const kind = 'removePerson';

  const RemoveModelPerson(this.id);

  final String id;

  @override
  Map<String, Object?> get _fields => {'type': kind, 'id': id};
}

/// Draws a route along the survey's legs through [stations], up to
/// [progress] of its length; answered by [ModelTrailInfo].
final class SetModelTrail extends ModelViewerCommand {
  static const kind = 'setTrail';

  const SetModelTrail({
    required this.id,
    required this.stations,
    required this.color,
    this.progress = 1,
  });

  final String id;
  final List<String> stations;
  final String color;
  final double progress;

  @override
  Map<String, Object?> get _fields => {
    'type': kind,
    'id': id,
    'stations': stations,
    'color': color,
    'progress': progress,
  };
}

final class SetModelTrailProgress extends ModelViewerCommand {
  static const kind = 'setTrailProgress';

  const SetModelTrailProgress(this.id, this.progress);

  final String id;
  final double progress;

  @override
  Map<String, Object?> get _fields => {
    'type': kind,
    'id': id,
    'progress': progress,
  };
}

final class RemoveModelTrail extends ModelViewerCommand {
  static const kind = 'removeTrail';

  const RemoveModelTrail(this.id);

  final String id;

  @override
  Map<String, Object?> get _fields => {'type': kind, 'id': id};
}

/// A photo shown on a station: [url] as `ModelViewerAssetServer.serveMedia`
/// returned it.
class ModelStationPhoto {
  const ModelStationPhoto({required this.url, required this.caption});

  final String url;
  final String caption;
}

/// Shows each station's photos when it is tapped, with a camera marker on
/// every station that has some. An empty map takes them all away.
final class SetModelStationMedia extends ModelViewerCommand {
  static const kind = 'setStationMedia';

  const SetModelStationMedia(this.media);

  final Map<String, List<ModelStationPhoto>> media;

  @override
  Map<String, Object?> get _fields => {
    'type': kind,
    'media': {
      for (final e in media.entries)
        e.key: [
          for (final p in e.value) {'url': p.url, 'caption': p.caption},
        ],
    },
  };
}

/// Hands the full viewer's page the [state] of the viewer it was opened from
/// ([ModelViewerOpenFull]); the page opens the model only then, and reports
/// it drawn once it shows the same view.
final class ResumeModelView extends ModelViewerCommand {
  static const kind = 'resumeView';

  const ResumeModelView(this.state);

  final Map<String, Object?> state;

  @override
  Map<String, Object?> get _fields => {'type': kind, 'state': state};
}
