import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_row_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_server_link_repository.dart';

/// A document link an installation took down, as this device remembers it.
class SilexgisRemovedLink {
  const SilexgisRemovedLink({
    required this.entryUuid,
    required this.documentUuid,
    required this.targetKind,
    required this.targetId,
    required this.toldAt,
    this.localUuid,
  });

  /// The remembered entry's own identifier: the installation's for the link.
  final Uuid entryUuid;
  final Uuid documentUuid;

  /// `feature`, `tripRecording` or `tripPoint`, as the link travels.
  final String targetKind;
  final Uuid targetId;

  /// When this device was told.
  final int toldAt;

  /// The local link that went with it, when there was one. The phones this
  /// one shares archives with may still have it under this identifier.
  final Uuid? localUuid;

  SilexgisLinkKey get key => (documentUuid, targetId);
}

/// The document links an installation took down, so that one brought back by
/// a sync archive is not hung there again.
///
/// A link is named by its document and target together, because the phone the
/// archive comes from may have hung the same pair under another identifier.
/// Hanging the document there anew is a decision of its own and does go up,
/// so only a link made before this device was told of the removal is taken
/// for the one that was removed.
class SilexgisRemovedLinks {
  SilexgisRemovedLinks.of(Iterable<SilexgisHeldItem> held)
    : all = <SilexgisRemovedLink>[for (final item in held) ?_read(item)];

  final List<SilexgisRemovedLink> all;

  late final Map<SilexgisLinkKey, int> _toldAt = () {
    final latest = <SilexgisLinkKey, int>{};
    for (final link in all) {
      final known = latest[link.key];
      if (known == null || link.toldAt > known) latest[link.key] = link.toldAt;
    }
    return latest;
  }();

  /// Whether the local link of [key], made at [hungAt], is one the
  /// installation took down.
  bool covers(SilexgisLinkKey key, int? hungAt) {
    final toldAt = _toldAt[key];
    return toldAt != null && (hungAt == null || hungAt <= toldAt);
  }

  /// Remembers that the installation took the link [linkId] down.
  static Future<void> remember(
    SilexgisHeldRowRepository heldRows,
    String profileUuid, {
    required String linkId,
    required Uuid documentUuid,
    required String targetKind,
    required Uuid targetId,
    Uuid? localUuid,
  }) => heldRows.recordRemovedThere(
    profileUuid,
    SyncUploadSection.documentLinks,
    Uuid.tryParse(linkId) ?? Uuid.v7(),
    // Named by the pair, whichever row stands for it here.
    entityTable: '',
    current: <String, Object?>{
      _document: documentUuid.toString(),
      _kind: targetKind,
      _target: targetId.toString(),
      _local: ?localUuid?.toString(),
    },
  );

  static const String _document = 'documentId';
  static const String _kind = 'targetKind';
  static const String _target = 'targetId';
  static const String _local = 'localId';

  static SilexgisRemovedLink? _read(SilexgisHeldItem item) {
    if (!item.isRemovedThere ||
        item.section != SyncUploadSection.documentLinks) {
      return null;
    }
    final document = Uuid.tryParse('${item.current?[_document]}');
    final target = Uuid.tryParse('${item.current?[_target]}');
    final kind = item.current?[_kind];
    if (document == null || target == null || kind is! String) return null;
    return SilexgisRemovedLink(
      entryUuid: item.entityUuid,
      documentUuid: document,
      targetKind: kind,
      targetId: target,
      toldAt: item.heldAt ?? 0,
      localUuid: Uuid.tryParse('${item.current?[_local]}'),
    );
  }
}
