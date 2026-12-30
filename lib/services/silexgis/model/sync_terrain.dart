/// One ground an installation has for a 3D view, as it names it to a phone.
///
/// The files behind an [id] never change: ground that was made again comes
/// with another one. The rectangle around it and its deepest level, which the
/// server names too, are left out: neither says which tiles there are.
class SyncTerrainGround {
  const SyncTerrainGround({
    required this.id,
    required this.url,
    required this.version,
    required this.surveyHeightOffsetM,
    required this.isDrawn,
    this.attribution,
    this.licence,
  });

  final String id;

  /// The folder of the tiles, relative to the installation's address or
  /// absolute.
  final String url;
  final String version;

  /// Added to an altitude above sea level before it is drawn against this
  /// ground.
  final double surveyHeightOffsetM;

  /// The installation's own 3D view draws this one when nobody chooses.
  final bool isDrawn;

  /// Plain text, or null when none was given.
  final String? attribution;
  final String? licence;

  /// Throws when [json] is not the list the contract promises: an entry left
  /// out would pass for ground that is gone.
  static List<SyncTerrainGround> listFrom(Map<String, Object?> json) => [
    for (final entry in json['grounds']! as List)
      _fromJson(entry as Map<String, Object?>),
  ];

  static SyncTerrainGround _fromJson(Map<String, Object?> json) {
    final offset = (json['surveyHeightOffsetM'] as num?)?.toDouble() ?? 0;
    if (!offset.isFinite) throw const FormatException('height offset');
    return SyncTerrainGround(
      id: json['id']! as String,
      url: json['url']! as String,
      version: json['version']! as String,
      surveyHeightOffsetM: offset,
      isDrawn: json['isDrawn'] == true,
      attribution: json['attribution'] as String?,
      licence: json['licence'] as String?,
    );
  }
}
