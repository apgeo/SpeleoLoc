/// How the file of a survey model is placed in the world, as the server that
/// read it worked it out.
///
/// For a point x, y, z of the file, (x − [originX], y − [originY]) turned
/// anticlockwise by [turnDeg] and multiplied by [horizontalScale] is metres
/// east and north of [longitude], [latitude]; its altitude is
/// [altitudeM] + (z − [originZ]).
class SyncSurveyModelPlacement {
  const SyncSurveyModelPlacement({
    required this.originX,
    required this.originY,
    required this.originZ,
    required this.longitude,
    required this.latitude,
    required this.turnDeg,
    required this.horizontalScale,
    this.altitudeM,
  });

  final double originX;
  final double originY;
  final double originZ;
  final double longitude;
  final double latitude;

  /// Null when the file's heights only count from each other.
  final double? altitudeM;

  /// From the file's north to true north, **anticlockwise** seen from above.
  final double turnDeg;
  final double horizontalScale;

  /// Null for anything that does not say where the file stands. The model is
  /// worth having without it, so nothing here throws.
  static SyncSurveyModelPlacement? fromJson(Object? json) {
    if (json is! Map) return null;
    double? number(String name) => switch (json[name]) {
      final num value when value.isFinite => value.toDouble(),
      _ => null,
    };
    final originX = number('originX');
    final originY = number('originY');
    final originZ = number('originZ');
    final longitude = number('longitude');
    final latitude = number('latitude');
    final turnDeg = number('turnDeg');
    final horizontalScale = number('horizontalScale');
    if (originX == null ||
        originY == null ||
        originZ == null ||
        longitude == null ||
        longitude.abs() > 180 ||
        latitude == null ||
        // At a pole there is no east to go by.
        latitude.abs() >= 90 ||
        turnDeg == null ||
        horizontalScale == null ||
        horizontalScale <= 0) {
      return null;
    }
    return SyncSurveyModelPlacement(
      originX: originX,
      originY: originY,
      originZ: originZ,
      longitude: longitude,
      latitude: latitude,
      altitudeM: number('altitudeM'),
      turnDeg: turnDeg,
      horizontalScale: horizontalScale,
    );
  }
}
