import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_batch.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_upload_builder.dart';

/// One upload attempt, kept from just before it is sent until every answer
/// in it is stored.
///
/// An answer lost on the way back is the ordinary case on a mobile
/// connection. The installation keeps the decisions of every batch it applied
/// under its identifier, so the same items sent again under the same one are
/// answered as the first time and nothing is written twice. Under a new
/// identifier every edit among them would meet the revision it had itself
/// written, and come back to the caver as a conflict with their own work.
///
/// The sections beside the feature rows are kept as they went, each with what
/// its part needs to store their answers. A section whose part does not run
/// the next time — the installation stopped serving it, or the caver stopped
/// sending files — is left out of the attempt sent again: the identifier is
/// looked up before anything in the batch is, so a server that applied the
/// batch answers with its stored decisions whatever is sent, and one that
/// never received it applies what is sent as a batch of its own. What was left
/// out goes again in a later run's own batches.
class SilexgisUploadInFlight {
  const SilexgisUploadInFlight({
    required this.batchId,
    required this.rows,
    this.clientFeatures = const <String>[],
    this.sections = const <SyncUploadSection, SilexgisKeptSection>{},
  });

  final String batchId;

  /// Each row as sent, with the local table and the stamp it was sent at —
  /// what the answer's revision is stored beside.
  final List<PendingUploadRow> rows;

  /// As the first attempt stated them: a server that never received it
  /// answers the rows by what this device said it understands.
  final List<String> clientFeatures;

  /// The other sections, each as it went. A section this build does not know
  /// is left out on reading.
  final Map<SyncUploadSection, SilexgisKeptSection> sections;

  /// The batch to send again: the same identifier, the same rows, and
  /// [restored] — the sections whose parts run this time, as they read them
  /// back.
  SyncUploadBatch batch(
    Map<SyncUploadSection, List<SyncUploadItem>> restored,
  ) => SyncUploadBatch(
    batchId: batchId,
    clientFeatures: clientFeatures,
    rows: <SyncUploadRow>[for (final row in rows) row.row],
    sections: restored,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'batchId': batchId,
    'clientFeatures': clientFeatures,
    'rows': <Map<String, Object?>>[
      for (final row in rows)
        <String, Object?>{
          'entityTable': row.entityTable,
          'entityUuid': row.entityUuid.toString(),
          'localUpdatedAt': row.localUpdatedAt,
          'row': row.row.toJson(),
        },
    ],
    if (sections.isNotEmpty)
      'sections': <String, Object?>{
        for (final entry in sections.entries)
          entry.key.wireName: entry.value.toJson(),
      },
  };

  /// Throws a [FormatException] for a record this build cannot read.
  static SilexgisUploadInFlight fromJson(Map<String, Object?> json) {
    final rows = json['rows'];
    final features = json['clientFeatures'];
    final sections = json['sections'];
    if (json['batchId'] is! String ||
        (sections != null && sections is! Map) ||
        (features != null &&
            (features is! List || features.any((f) => f is! String))) ||
        rows is! List ||
        rows.any(
          (r) =>
              r is! Map ||
              r['row'] is! Map ||
              r['entityTable'] is! String ||
              r['entityUuid'] is! String ||
              (r['localUpdatedAt'] != null && r['localUpdatedAt'] is! num),
        )) {
      throw const FormatException('not a stored upload');
    }
    return SilexgisUploadInFlight(
      batchId: json['batchId']! as String,
      clientFeatures: <String>[
        for (final name in json['clientFeatures'] as List? ?? const <Object?>[])
          name as String,
      ],
      rows: <PendingUploadRow>[
        for (final entry
            in (json['rows'] as List? ?? const <Object?>[])
                .cast<Map<Object?, Object?>>())
          PendingUploadRow(
            row: SyncUploadRow.fromJson(
              Map<String, Object?>.from(entry['row']! as Map),
            ),
            entityTable: entry['entityTable']! as String,
            entityUuid: Uuid.parse(entry['entityUuid']! as String),
            localUpdatedAt: (entry['localUpdatedAt'] as num?)?.toInt(),
          ),
      ],
      sections: <SyncUploadSection, SilexgisKeptSection>{
        for (final MapEntry(:key, :value)
            in (sections as Map? ?? const <Object?, Object?>{}).entries)
          ?SyncUploadSection.tryParse(key as String?):
              SilexgisKeptSection.fromJson(value),
      },
    );
  }
}

/// One section of a kept attempt: its items as they went, and what its part
/// keeps beside them.
class SilexgisKeptSection {
  const SilexgisKeptSection({required this.items, this.kept});

  final List<Map<String, Object?>> items;
  final Object? kept;

  Map<String, Object?> toJson() => <String, Object?>{
    'items': items,
    'kept': kept,
  };

  /// Throws a [FormatException] for a record this build cannot read.
  static SilexgisKeptSection fromJson(Object? json) {
    if (json is! Map ||
        json['items'] is! List ||
        (json['items'] as List).any((i) => i is! Map)) {
      throw const FormatException('not a stored upload section');
    }
    return SilexgisKeptSection(
      items: <Map<String, Object?>>[
        for (final item in json['items'] as List)
          Map<String, Object?>.from(item as Map),
      ],
      kept: json['kept'],
    );
  }
}
