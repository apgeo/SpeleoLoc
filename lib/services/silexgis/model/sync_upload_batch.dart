import 'package:speleoloc/services/silexgis/model/geo_json_geometry.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_contract.dart';

/// The `kind` values an upload may carry.
///
/// A closed set, unlike the kind of a downloaded row: anything else is
/// answered `rejected` / `sync.kind_unsupported`. A `centerline` exists in the
/// field's type and is deliberately not carried by this contract.
enum SyncUploadKind {
  cave('cave'),
  caveEntrance('caveEntrance'),
  generic('generic');

  const SyncUploadKind(this.wireName);
  final String wireName;
}

/// How a position was obtained. Sent beside the geometry, and dropped with it
/// when the caller may not set this row's position.
///
/// Only the values a recorded exchange shows are named: the contract lists no
/// value set, and one the server does not take may refuse the whole row. A
/// value is added here once a recording carries it.
enum PositionQuality {
  unknown('unknown');

  const PositionQuality(this.wireName);
  final String wireName;
}

/// One row going up.
///
/// **An upload is a partial write: a member this row does not carry is one the
/// server leaves alone.** That cuts both ways, and the two halves are handled
/// differently here.
///
/// [name] and [description] are stated on every row, whether or not they
/// changed. The row carries the [baseRevision] the device last read, so a
/// server that has moved on refuses it rather than taking the device's older
/// text — a compare-and-set on fields the device owns, not a blind overwrite.
/// It is also the only way the device's text reaches the server at all, since
/// an absent member and an explicit `null` are the same value on this wire and
/// neither clears anything.
///
/// [properties] is the opposite case, and the reason it is not simply lumped
/// in: an **empty** document is a value, and sending one replaces whatever was
/// stored. So it goes on the wire only when this row actually carries one, and
/// a row built to change a single field leaves the stored document alone.
class SyncUploadRow implements SyncUploadItem {
  const SyncUploadRow({
    required this.id,
    required this.kind,
    required this.baseRevision,
    this.deleted = false,
    this.parentId,
    this.name,
    this.description,
    this.featureTypeCode,
    this.caveTypeCode,
    this.entranceTypeCode,
    this.isMain = false,
    this.geometry,
    this.altitude,
    this.positionQuality,
    this.properties = const <String, Object?>{},
    this.clientUpdatedAt,
  });

  /// A tombstone going up. Arbitrated on [baseRevision] exactly as an edit is,
  /// and carrying nothing else: the row is being removed, so none of its
  /// content is a statement worth making.
  const SyncUploadRow.delete({
    required this.id,
    required this.kind,
    required this.baseRevision,
  }) : deleted = true,
       parentId = null,
       name = null,
       description = null,
       featureTypeCode = null,
       caveTypeCode = null,
       entranceTypeCode = null,
       isMain = false,
       geometry = null,
       altitude = null,
       positionQuality = null,
       properties = const <String, Object?>{},
       clientUpdatedAt = null;

  /// The device's own identifier, adopted verbatim. Never re-key a row: an
  /// identifier already in use by a row this account may not read is answered
  /// `sync.id_conflict`, and re-keying is what a translation table is, which
  /// this contract exists without.
  final String id;

  final SyncUploadKind kind;

  /// The `updatedAt` the device last saw for this row, or null for a new row.
  /// The only thing arbitrated on — never the device's own clock.
  final String? baseRevision;

  final bool deleted;

  /// The container. A request, not a declaration: the server makes the edge,
  /// and it is read only when the row is **new**. On an existing row it is
  /// inert, so a row sent with a different container comes back `updated`
  /// while the edge stays where it was.
  final String? parentId;

  /// At most 255 characters.
  final String? name;
  final String? description;

  /// The kind, by its stable code, never by a numeric id. Read only on a
  /// create.
  final String? featureTypeCode;
  final String? caveTypeCode;
  final String? entranceTypeCode;

  /// For an entrance: whether it is the cave's main one, which is what the
  /// cave's own map point follows.
  final bool isMain;

  final GeoJsonGeometry? geometry;
  final double? altitude;
  final PositionQuality? positionQuality;

  /// The device's own identifiers and codes. **No coordinate may ever go in
  /// here**: the document is handed to every reader of the row with no
  /// protection filter anywhere on its path, and for every kind on this
  /// channel except `cave_place` and `surface_area` there is no schema to
  /// refuse one either.
  final Map<String, Object?> properties;

  /// When the device believes it last wrote the row. Stored as provenance and
  /// never consulted in the arbitration.
  final String? clientUpdatedAt;

  bool get isNew => baseRevision == null;

  /// A row as [toJson] wrote it. Used to send a stored attempt again exactly
  /// as it first went: the installation answers a batch identifier it has
  /// seen with its decisions on the rows sent the first time.
  ///
  /// Throws a [FormatException] for one this build did not write, a value of
  /// the wrong type included.
  static SyncUploadRow fromJson(Map<String, Object?> json) {
    final id =
        _read<String>(json, 'id') ?? (throw const FormatException('no id'));
    final kind = SyncUploadKind.values.firstWhere(
      (k) => k.wireName == json['kind'],
      orElse: () => throw FormatException('unknown kind', json['kind']),
    );
    final baseRevision = _read<String>(json, 'baseRevision');
    if (json['deleted'] == true) {
      return SyncUploadRow.delete(
        id: id,
        kind: kind,
        baseRevision: baseRevision,
      );
    }
    final quality = json['positionQuality'];
    return SyncUploadRow(
      id: id,
      kind: kind,
      baseRevision: baseRevision,
      parentId: _read<String>(json, 'parentId'),
      name: _read<String>(json, 'name'),
      description: _read<String>(json, 'description'),
      featureTypeCode: _read<String>(json, 'featureTypeCode'),
      caveTypeCode: _read<String>(json, 'caveTypeCode'),
      entranceTypeCode: _read<String>(json, 'entranceTypeCode'),
      isMain: _read<bool>(json, 'isMain') ?? false,
      geometry: GeoJsonGeometry.fromJson(json['geometry']),
      altitude: _read<num>(json, 'altitude')?.toDouble(),
      positionQuality: quality == null
          ? null
          : PositionQuality.values.firstWhere(
              (q) => q.wireName == quality,
              orElse: () =>
                  throw FormatException('unknown position quality', quality),
            ),
      properties: json['properties'] is Map
          ? Map<String, Object?>.from(json['properties']! as Map)
          : const <String, Object?>{},
      clientUpdatedAt: _read<String>(json, 'clientUpdatedAt'),
    );
  }

  /// [json]'s [key] when it is absent or a [T]; anything else is a row this
  /// build did not write.
  static T? _read<T extends Object>(Map<String, Object?> json, String key) {
    final value = json[key];
    if (value == null) return null;
    if (value is T) return value;
    throw FormatException('$key is not a $T', value);
  }

  @override
  Map<String, Object?> toJson() {
    final json = <String, Object?>{
      'id': id,
      'kind': kind.wireName,
      'baseRevision': baseRevision,
      'deleted': deleted,
      'isMain': isMain,
    };
    if (deleted) return json;

    json['name'] = name;
    json['description'] = description;
    // Emitted only when there is one to state. An empty map is not "no
    // opinion" — it is a property document with nothing in it, and it would
    // replace the codes the row already carries.
    if (properties.isNotEmpty) json['properties'] = properties;

    // Read only on a create, and inert on an update — so sent only where the
    // server will look at them, rather than sent everywhere and ignored.
    if (isNew) {
      if (parentId != null) json['parentId'] = parentId;
      if (featureTypeCode != null) json['featureTypeCode'] = featureTypeCode;
      if (caveTypeCode != null) json['caveTypeCode'] = caveTypeCode;
      if (entranceTypeCode != null) json['entranceTypeCode'] = entranceTypeCode;
    }

    // Absent means "leave the stored position alone", which is what a device
    // with no fix of its own wants: it has nothing to assert, and a null here
    // would not clear one anyway.
    if (geometry != null) json['geometry'] = geometry!.toJson();
    if (altitude != null) json['altitude'] = altitude;
    if (positionQuality != null) {
      json['positionQuality'] = positionQuality!.wireName;
    }
    if (clientUpdatedAt != null) json['clientUpdatedAt'] = clientUpdatedAt;
    return json;
  }
}

/// One upload attempt.
class SyncUploadBatch {
  const SyncUploadBatch({
    required this.batchId,
    this.rows = const <SyncUploadRow>[],
    this.sections = const <SyncUploadSection, List<SyncUploadItem>>{},
    this.clientFeatures = const <String>[],
  });

  /// Minted by the device, per **attempt**. Sending the same one again returns
  /// the first answer and writes nothing, which is what makes a resend safe
  /// when the answer was lost on the way back. Never reuse one for different
  /// rows, and never mint a new one for a resend of the same rows — a batch
  /// split for `uploadRowsMax` is several attempts and gets an identifier
  /// each.
  final String batchId;

  /// Applied in the order given, so a container may be created earlier in the
  /// same batch than the row that hangs under it. A row may appear only once;
  /// a batch naming one twice is refused whole.
  final List<SyncUploadRow> rows;

  /// Every section beside [rows]. An entry for [SyncUploadSection.rows] here
  /// is ignored: the feature rows are typed and travel in [rows].
  final Map<SyncUploadSection, List<SyncUploadItem>> sections;

  /// Behaviours beyond the first contract this device understands. A server
  /// answers only in ways a device opted into here, so a name goes in only
  /// from the build that handles what it unlocks. Omitted from the wire while
  /// empty, which keeps a rows-only upload exactly as it was before sections.
  final List<String> clientFeatures;

  /// Items across every section, which is what `uploadRowsMax` counts.
  int get itemCount =>
      rows.length +
      sections.entries
          .where((e) => e.key != SyncUploadSection.rows)
          .fold(0, (sum, e) => sum + e.value.length);

  Map<String, Object?> toJson() {
    final others = <String, Object?>{
      for (final section in SyncUploadSection.values)
        if (section != SyncUploadSection.rows &&
            (sections[section]?.isNotEmpty ?? false))
          section.wireName: sections[section]!
              .map((item) => item.toJson())
              .toList(growable: false),
    };
    return <String, Object?>{
      'batchId': batchId,
      'contractVersion': SilexgisContract.version,
      if (clientFeatures.isNotEmpty) 'clientFeatures': clientFeatures,
      // Stated whenever nothing else is, so a rows-only upload is the same
      // bytes a device sent before sections existed.
      if (rows.isNotEmpty || others.isEmpty)
        SyncUploadSection.rows.wireName: rows
            .map((r) => r.toJson())
            .toList(growable: false),
      ...others,
    };
  }
}
